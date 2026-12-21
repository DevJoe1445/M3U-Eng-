-- Serviços (DNS dos servidores IPTV) cadastrados pelo administrador e lidos pelo app da TV.
-- Rode DEPOIS de 20261221010000_device_mac.sql.

create table if not exists public.services (
    id uuid primary key default gen_random_uuid(),
    name text not null check (length(trim(name)) > 0),
    dns text not null check (length(trim(dns)) > 0),
    created_at timestamptz not null default now()
);

alter table public.services enable row level security;
revoke all on public.services from anon, authenticated;

drop function if exists public.get_services(text);
drop function if exists public.admin_list_services();
drop function if exists public.admin_save_service(uuid, text, text);
drop function if exists public.admin_delete_service(uuid);

-- O app só recebe a lista de serviços se o aparelho estiver ativo e dentro da validade.
create function public.get_services(p_device_id text)
returns table (id uuid, name text, dns text)
language sql
security definer
set search_path = public, pg_temp
as $$
    select s.id, s.name, s.dns
    from public.services as s
    where exists (
        select 1 from public.device_licenses as l
        where l.device_id = public.normalize_mac(p_device_id)
          and l.status = 'active'
          and l.expires_at > now()
    )
    order by s.name;
$$;

create function public.admin_list_services()
returns table (id uuid, name text, dns text)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    if not exists (select 1 from public.activation_admins as a where a.user_id = auth.uid()) then
        raise exception 'not_authorized' using errcode = '42501';
    end if;
    return query select s.id, s.name, s.dns from public.services as s order by s.name;
end;
$$;

create function public.admin_save_service(p_id uuid, p_name text, p_dns text)
returns table (id uuid, name text, dns text)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_id uuid;
begin
    if not exists (select 1 from public.activation_admins as a where a.user_id = auth.uid()) then
        raise exception 'not_authorized' using errcode = '42501';
    end if;
    if p_id is null then
        insert into public.services as s (name, dns)
        values (trim(p_name), trim(p_dns))
        returning s.id into v_id;
    else
        update public.services as s set name = trim(p_name), dns = trim(p_dns)
        where s.id = p_id
        returning s.id into v_id;
    end if;
    return query select s.id, s.name, s.dns from public.services as s where s.id = v_id;
end;
$$;

create function public.admin_delete_service(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    if not exists (select 1 from public.activation_admins as a where a.user_id = auth.uid()) then
        raise exception 'not_authorized' using errcode = '42501';
    end if;
    delete from public.services as s where s.id = p_id;
end;
$$;

revoke all on function public.get_services(text) from public;
revoke all on function public.admin_list_services() from public;
revoke all on function public.admin_save_service(uuid, text, text) from public;
revoke all on function public.admin_delete_service(uuid) from public;

grant execute on function public.get_services(text) to anon, authenticated;
grant execute on function public.admin_list_services() to authenticated;
grant execute on function public.admin_save_service(uuid, text, text) to authenticated;
grant execute on function public.admin_delete_service(uuid) to authenticated;

notify pgrst, 'reload schema';
