-- 15/12/2026: Kelson perdeu o celular e o acesso ao e-mail antigo.
-- Login dele passa a ser santoskelson046@gmail.com (pedido do Natham).
do $$
declare v_uid uuid; v_novo text := 'santoskelson046@gmail.com';
begin
  select user_id into v_uid from public.barbeiros where slug = 'kelson';
  if v_uid is null then raise exception 'Kelson sem user_id'; end if;
  if exists (select 1 from auth.users where lower(email) = v_novo and id <> v_uid) then
    raise exception 'Esse e-mail já é de outro login';
  end if;
  update auth.users set email = v_novo, email_confirmed_at = coalesce(email_confirmed_at, now()), updated_at = now() where id = v_uid;
  update auth.identities
     set identity_data = identity_data || jsonb_build_object('email', v_novo), updated_at = now()
   where user_id = v_uid and provider = 'email';
end $$;
select u.email, i.identity_data->>'email' as identidade, b.nome
  from public.barbeiros b join auth.users u on u.id = b.user_id
  left join auth.identities i on i.user_id = u.id and i.provider = 'email'
 where b.slug = 'kelson';
