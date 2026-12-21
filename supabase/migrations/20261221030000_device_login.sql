-- Login automático por aparelho: o revendedor cadastra DNS, usuário e senha no app admin
-- e a TV entra sozinha depois de ativada.

alter table public.device_licenses
    add column if not exists login_label text,
    add column if not exists login_dns text,
    add column if not exists login_user text,
    add column if not exists login_pass text;

drop function if exists public.admin_list_devices();
drop function if exists public.admin_set_device_login(text, text, text, text, text);
drop function if exists public.get_device_login(text);

create function public.admin_list_devices()
returns table (
    device_id text,
    status text,
    expires_at timestamptz,
    created_at timestamptz,
    note text,
    last_seen_at timestamptz,
    login_label text,
    login_dns text,
    login_user text,
    login_pass text
)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    if not exists (
        select 1 from public.activation_admins as a where a.user_id = auth.uid()
    ) then
        raise exception 'not_authorized' using errcode = '42501';
    end if;

    return query
    select l.device_id, l.status, l.expires_at, l.created_at, l.note, l.last_seen_at,
           l.login_label, l.login_dns, l.login_user, l.login_pass
    from public.device_licenses as l
    order by coalesce(l.last_seen_at, l.created_at) desc;
end;
$$;

-- Cadastra (ou limpa, se vier vazio) o login do aparelho.
create function public.admin_set_device_login(
    p_device_id text,
    p_label text,
    p_dns text,
    p_user text,
    p_pass text
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_mac text := public.normalize_mac(p_device_id);
begin
    if not exists (select 1 from public.activation_admins as a where a.user_id = auth.uid()) then
        raise exception 'not_authorized' using errcode = '42501';
    end if;

    update public.device_licenses as l
    set login_label = nullif(btrim(coalesce(p_label, '')), ''),
        login_dns   = nullif(btrim(coalesce(p_dns, '')), ''),
        login_user  = nullif(btrim(coalesce(p_user, '')), ''),
        login_pass  = nullif(btrim(coalesce(p_pass, '')), '')
    where l.device_id = v_mac;
end;
$$;

-- A TV só recebe o login se estiver ativa e dentro da validade.
create function public.get_device_login(p_device_id text)
returns table (label text, dns text, username text, password text)
language sql
security definer
set search_path = public, pg_temp
as $$
    select coalesce(l.login_label, 'Servidor'), l.login_dns, l.login_user, l.login_pass
    from public.device_licenses as l
    where l.device_id = public.normalize_mac(p_device_id)
      and l.status = 'active'
      and l.expires_at > now()
      and l.login_dns is not null
      and l.login_user is not null
      and l.login_pass is not null;
$$;

revoke all on function public.admin_list_devices() from public;
revoke all on function public.admin_set_device_login(text, text, text, text, text) from public;
revoke all on function public.get_device_login(text) from public;

grant execute on function public.admin_list_devices() to authenticated;
grant execute on function public.admin_set_device_login(text, text, text, text, text) to authenticated;
grant execute on function public.get_device_login(text) to anon, authenticated;

notify pgrst, 'reload schema';
