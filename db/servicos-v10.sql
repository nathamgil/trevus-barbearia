-- =====================================================================
--  v10 (14/12/2026) — pedido do Hariel e do Júnior: corte infantil não
--  pode mais ser marcado pelo site de sexta a domingo.
--  servicos.dias_bloqueados = dias da semana (0 = domingo … 6 = sábado)
--  em que o CLIENTE não marca esse serviço pelo site. O painel (balcão)
--  continua livre: o barbeiro decide se encaixa.
-- =====================================================================
alter table public.servicos add column if not exists dias_bloqueados smallint[];
alter table public.servicos add column if not exists regra_dias text;

update public.servicos
   set dias_bloqueados = array[5,6,0]::smallint[],
       regra_dias = 'de segunda a quinta',
       descricao = 'Para crianças de até 6 anos. Só de segunda a quinta.'
 where slug = 'corte-infantil';

-- os serviços da lista podem ser marcados nesse dia?
create or replace function public.servicos_no_dia(p_servicos uuid[], p_data date)
returns boolean language sql stable security definer set search_path = public as $$
  select not exists (
    select 1 from public.servicos s
     where s.id = any(p_servicos) and s.dias_bloqueados is not null
       and extract(dow from p_data)::smallint = any(s.dias_bloqueados));
$$;

-- o site só mostra horário nos dias permitidos (e os dias bloqueados aparecem sem vaga)
create or replace function public.slots_disponiveis(p_data date, p_servicos uuid[], p_barbeiro_id uuid default null)
returns setof time
language sql stable security definer set search_path = public as $$
  select distinct s
    from public.barbeiros b,
         lateral public.slots_barbeiro(p_data, public.duracao_servicos(p_servicos), b.id) s
   where b.ativo and (p_barbeiro_id is null or b.id = p_barbeiro_id)
     and public.barbeiro_faz(p_servicos, b.id)
     and public.servicos_no_dia(p_servicos, p_data)
   order by s;
$$;

-- trava no banco: marcação ou remarcação feita pelo site num dia bloqueado
create or replace function public.trava_servico_no_dia()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_nome text; v_regra text;
begin
  if new.origem <> 'site' or new.status in ('cancelado','expirado') then return new; end if;
  -- horário antigo (marcado antes da regra) continua valendo: só confere se mudou dia ou serviço
  if tg_op = 'UPDATE' and new.data = old.data and new.servicos = old.servicos then return new; end if;
  select s.nome, s.regra_dias into v_nome, v_regra
    from public.servicos s
   where s.id in (select (x->>'id')::uuid from jsonb_array_elements(coalesce(new.servicos, '[]'::jsonb)) x)
     and s.dias_bloqueados is not null
     and extract(dow from new.data)::smallint = any(s.dias_bloqueados)
   limit 1;
  if v_nome is not null then
    raise exception 'SERVICO_FORA_DO_DIA'
      using hint = v_nome || ' só pode ser marcado ' || coalesce(v_regra, 'em outros dias') || '. Escolha outro dia.';
  end if;
  return new;
end;
$$;
drop trigger if exists agendamentos_servico_no_dia on public.agendamentos;
create trigger agendamentos_servico_no_dia
  before insert or update of data, servicos on public.agendamentos
  for each row execute function public.trava_servico_no_dia();

revoke all on function public.servicos_no_dia(uuid[],date) from public, anon, authenticated;
revoke all on function public.trava_servico_no_dia() from public, anon, authenticated;
grant execute on function public.slots_disponiveis(date,uuid[],uuid) to anon, authenticated;
