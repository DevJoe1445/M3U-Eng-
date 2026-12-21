-- Ativação por MAC: o código do aparelho passa a ser um MAC (AA:BB:CC:DD:EE:FF).
-- O admin também pode ativar um MAC antes de a TV abrir o app.

drop function if exists public.register_device(uuid);
drop function if exists public.get_device_activation(uuid);
drop function if exists public.admin_set_device_access(uuid, text, text);
drop function if exists public.admin_list_devices();

alter table public.device_licenses
    alter column device_id type text using upper(device_id::text);

-- Códigos UUID da versão anterior não identificam mais nenhum aparelho.
delete from public.device_licenses
where device_id !~ '^([0-9A-F]{2}:){5}[0-9A-F]{2}$';

alter table public.device_licenses
    add column if not exists note text,
    add column if not exists last_seen_at timestamptz;

create or replace function public.normalize_mac(p_mac text)
returns text
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
    v_hex text := upper(regexp_replace(coalesce(p_mac, ''), '[^0-9A-Fa-f]', '', 'g'));
begin
    if length(v_hex) <> 12 then
        raise exception 'invalid_mac' using errcode = '22023';
    end if;
    return regexp_replace(v_hex, '(..)(?!$)', '\1:', 'g');
end;
$$;

create function public.register_device(p_device_id text)
returns table (device_id text, status text, expires_at timestamptz)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_mac text := public.normalize_mac(p_device_id);
begin
    insert into public.device_licenses as l (device_id, last_seen_at)
    values (v_mac, now())
    on conflict on constraint device_licenses_pkey
    do update set last_seen_at = now();

    return query
    select l.device_id, l.status, l.expires_at
    from public.device_licenses as l
    where l.device_id = v_mac;
end;
$$;

create function public.get_device_activation(p_device_id text)
returns table (status text, expires_at timestamptz)
language sql
security definer
set search_path = public, pg_temp
as $$
    select l.status, l.expires_at
    from public.device_licenses as l
    where l.device_id = public.normalize_mac(p_device_id);
$$;

create function public.admin_list_devices()
returns table (
    device_id text,
    status text,
    expires_at timestamptz,
    created_at timestamptz,
    note text,
    last_seen_at timestamptz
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
    select l.device_id, l.status, l.expires_at, l.created_at, l.note, l.last_seen_at
    from public.device_licenses as l
    order by coalesce(l.last_seen_at, l.created_at) desc;
end;
$$;

create function public.admin_set_device_access(
    p_device_id text,
    p_action text,
    p_period text default null,
    p_note text default null
)
returns table (device_id text, status text, expires_at timestamptz)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_mac text := public.normalize_mac(p_device_id);
    v_duration interval;
begin
    if not exists (
        select 1 from public.activation_admins as a where a.user_id = auth.uid()
    ) then
        raise exception 'not_authorized' using errcode = '42501';
    end if;

    -- Permite cadastrar o MAC pelo painel antes de a TV abrir o app.
    insert into public.device_licenses (device_id)
    values (v_mac)
    on conflict on constraint device_licenses_pkey do nothing;

    if p_note is not null then
        update public.device_licenses as l
        set note = nullif(trim(p_note), ''), updated_at = now()
        where l.device_id = v_mac;
    end if;

    if p_action = 'block' then
        update public.device_licenses as l
        set status = 'blocked', updated_at = now()
        where l.device_id = v_mac;
    elsif p_action = 'unblock' then
        update public.device_licenses as l
        set status = case when l.expires_at is null then 'pending' else 'active' end,
            updated_at = now()
        where l.device_id = v_mac;
    elsif p_action = 'activate' then
        v_duration := case p_period
            when '1_day' then interval '1 day'
            when '7_days' then interval '7 days'
            when '1_month' then interval '1 month'
            when '3_months' then interval '3 months'
            when '6_months' then interval '6 months'
            when '1_year' then interval '1 year'
            else null
        end;

        if v_duration is null then
            raise exception 'invalid_period' using errcode = '22023';
        end if;

        update public.device_licenses as l
        set status = 'active',
            expires_at = greatest(coalesce(l.expires_at, now()), now()) + v_duration,
            updated_at = now()
        where l.device_id = v_mac;
    elsif p_action = 'note' then
        null;
    elsif p_action = 'delete' then
        delete from public.device_licenses as l where l.device_id = v_mac;
    else
        raise exception 'invalid_action' using errcode = '22023';
    end if;

    return query
    select l.device_id, l.status, l.expires_at
    from public.device_licenses as l
    where l.device_id = v_mac;
end;
$$;

revoke all on function public.normalize_mac(text) from public;
revoke all on function public.register_device(text) from public;
revoke all on function public.get_device_activation(text) from public;
revoke all on function public.admin_list_devices() from public;
revoke all on function public.admin_set_device_access(text, text, text, text) from public;

grant execute on function public.normalize_mac(text) to anon, authenticated;
grant execute on function public.register_device(text) to anon, authenticated;
grant execute on function public.get_device_activation(text) to anon, authenticated;
grant execute on function public.admin_list_devices() to authenticated;
grant execute on function public.admin_set_device_access(text, text, text, text) to authenticated;

notify pgrst, 'reload schema';
