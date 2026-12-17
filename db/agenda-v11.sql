-- =====================================================================
--  v11 (17/12/2026) — pedido do Natham:
--  1. Abrir 22, 28 e 29/12 pra todo mundo marcar (fim de ano). Hoje
--     segunda é só o Kelson à tarde e terça o Hariel folga. Novo:
--     expediente_extra = horário de UM dia específico para um barbeiro
--     (vale mais que o horário da semana; feriado continua cortando).
--  2. Corte infantil também fora em 23, 24, 29, 30 e 31/12
--     (servicos.datas_bloqueadas, além dos dias da semana da v10).
--  3. Marca 28/12 10:30 pelo plano do Natham: ele com o Hariel,
--     José Carlos (padrasto) com o Kelson, João Carlos (irmão) com o Júnior.
-- =====================================================================

-- 1. dia extra de trabalho ------------------------------------------------
create table if not exists public.expediente_extra (
  data         date not null,
  barbeiro_id  uuid not null references public.barbeiros(id) on delete cascade,
  abre         time not null,
  fecha        time not null,
  pausa_inicio time,
  pausa_fim    time,
  primary key (data, barbeiro_id),
  constraint extra_coerente check (fecha > abre)
);
alter table public.expediente_extra enable row level security;
drop policy if exists expediente_extra_leitura on public.expediente_extra;
create policy expediente_extra_leitura on public.expediente_extra for select using (true);
grant select on public.expediente_extra to anon, authenticated;

create or replace function public.janela_barbeiro(p_data date, p_barbeiro_id uuid)
returns table (abre time, fecha time, pausa_inicio time, pausa_fim time)
language sql stable security definer set search_path = public as $$
  with base as (
    select x.abre, x.fecha, x.pausa_inicio, x.pausa_fim
      from public.expediente_extra x
     where x.barbeiro_id = p_barbeiro_id and x.data = p_data
    union all
    select e.abre, e.fecha, e.pausa_inicio, e.pausa_fim
      from public.expediente e
     where e.barbeiro_id = p_barbeiro_id
       and e.dia_semana = extract(dow from p_data)::smallint
       and e.aberto
       and not exists (select 1 from public.expediente_extra x
                        where x.barbeiro_id = p_barbeiro_id and x.data = p_data)
  )
  select case when f.data is not null then greatest(b.abre, f.abre) else b.abre end,
         case when f.data is not null then least(b.fecha, f.fecha) else b.fecha end,
         case when f.data is not null then null else b.pausa_inicio end,
         case when f.data is not null then null else b.pausa_fim end
    from base b
    left join public.feriados f on f.data = p_data
   where (f.data is null or f.abre is not null);
$$;

insert into public.expediente_extra (data, barbeiro_id, abre, fecha, pausa_inicio, pausa_fim)
select d::date, b.id, '08:00', '20:00', '12:00', '13:00'
  from unnest(array['2026-12-22','2026-12-28','2026-12-29']::date[]) d, public.barbeiros b
 where b.slug in ('kelson','junior','hariel')
on conflict (data, barbeiro_id) do update
  set abre = excluded.abre, fecha = excluded.fecha, pausa_inicio = excluded.pausa_inicio, pausa_fim = excluded.pausa_fim;

-- 2. datas sem corte infantil -------------------------------------------
alter table public.servicos add column if not exists datas_bloqueadas date[];
update public.servicos
   set datas_bloqueadas = array['2026-12-23','2026-12-24','2026-12-29','2026-12-30','2026-12-31']::date[]
 where slug = 'corte-infantil';

create or replace function public.servicos_no_dia(p_servicos uuid[], p_data date)
returns boolean language sql stable security definer set search_path = public as $$
  select not exists (
    select 1 from public.servicos s
     where s.id = any(p_servicos)
       and ((s.dias_bloqueados is not null and extract(dow from p_data)::smallint = any(s.dias_bloqueados))
         or (s.datas_bloqueadas is not null and p_data = any(s.datas_bloqueadas))));
$$;

create or replace function public.trava_servico_no_dia()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_nome text; v_regra text; v_data boolean;
begin
  if new.origem <> 'site' or new.status in ('cancelado','expirado') then return new; end if;
  if tg_op = 'UPDATE' and new.data = old.data and new.servicos = old.servicos then return new; end if;
  select s.nome, s.regra_dias, coalesce(new.data = any(s.datas_bloqueadas), false) into v_nome, v_regra, v_data
    from public.servicos s
   where s.id in (select (x->>'id')::uuid from jsonb_array_elements(coalesce(new.servicos, '[]'::jsonb)) x)
     and ((s.dias_bloqueados is not null and extract(dow from new.data)::smallint = any(s.dias_bloqueados))
       or (s.datas_bloqueadas is not null and new.data = any(s.datas_bloqueadas)))
   limit 1;
  if v_nome is not null then
    raise exception 'SERVICO_FORA_DO_DIA'
      using hint = case when v_data then v_nome || ' não está disponível nesse dia. Escolha outro dia.'
                        else v_nome || ' só pode ser marcado ' || coalesce(v_regra, 'em outros dias') || '. Escolha outro dia.' end;
  end if;
  return new;
end;
$$;
revoke all on function public.servicos_no_dia(uuid[],date) from public, anon, authenticated;
revoke all on function public.trava_servico_no_dia() from public, anon, authenticated;

-- 3. horários do Natham em 28/12 10:30 -----------------------------------
do $$
declare v_a uuid := (select id from public.assinantes where lower(email) = 'nathamgil10@gmail.com' and ilimitado limit 1);
        r record;
begin
  if v_a is null then raise exception 'Assinante do Natham não encontrado'; end if;
  for r in select * from (values ('hariel','Natham'), ('kelson','José Carlos (padrasto do Natham)'), ('junior','João Carlos (irmão do Natham)')) t(slug, quem) loop
    if not exists (select 1 from public.agendamentos ag join public.barbeiros b on b.id = ag.barbeiro_id
                    where ag.assinante_id = v_a and b.slug = r.slug and ag.data = '2026-12-28' and ag.inicio = '10:30'
                      and ag.status not in ('cancelado','expirado')) then
      perform public.marca_plano(v_a, null, (select id from public.barbeiros where slug = r.slug),
                                 '2026-12-28', '10:30', null, 'Corte de ' || r.quem, 'balcao', true);
    end if;
  end loop;
end $$;

select ag.data, ag.inicio, ag.fim, ag.barbeiro_nome, ag.servico_nome, ag.observacao, ag.status
  from public.agendamentos ag
 where ag.data = '2026-12-28' and ag.inicio = '10:30' and ag.status not in ('cancelado','expirado')
 order by ag.barbeiro_nome;
