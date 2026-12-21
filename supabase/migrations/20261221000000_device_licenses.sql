create table public.device_licenses (
    device_id uuid primary key,
    status text not null default 'pending'
        check (status in ('pending', 'active', 'blocked')),
    expires_at timestamptz,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.activation_admins (
    user_id uuid primary key references auth.users (id) on delete cascade,
    created_at timestamptz not null default now()
);

alter table public.device_licenses enable row level security;
alter table public.activation_admins enable row level security;

create function public.register_device(p_device_id uuid)
returns table (device_id uuid, status text, expires_at timestamptz)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    insert into public.device_licenses (device_id)
    values (p_device_id)
    on conflict (device_id) do nothing;

    return query
    select l.device_id, l.status, l.expires_at
    from public.device_licenses as l
    where l.device_id = p_device_id;
end;
$$;

create function public.get_device_activation(p_device_id uuid)
returns table (status text, expires_at timestamptz)
language sql
security definer
set search_path = public, pg_temp
as $$
    select l.status, l.expires_at
    from public.device_licenses as l
    where l.device_id = p_device_id;
$$;

create function public.admin_list_devices()
returns table (device_id uuid, status text, expires_at timestamptz, created_at timestamptz)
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
    select l.device_id, l.status, l.expires_at, l.created_at
    from public.device_licenses as l
    order by l.created_at desc;
end;
$$;

create function public.admin_set_device_access(
    p_device_id uuid,
    p_action text,
    p_period text default null
)
returns table (device_id uuid, status text, expires_at timestamptz)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_duration interval;
begin
    if not exists (
        select 1 from public.activation_admins as a where a.user_id = auth.uid()
    ) then
        raise exception 'not_authorized' using errcode = '42501';
    end if;

    if p_action = 'block' then
        update public.device_licenses as l
        set status = 'blocked', updated_at = now()
        where l.device_id = p_device_id;
    elsif p_action = 'unblock' then
        update public.device_licenses as l
        set status = 'active', updated_at = now()
        where l.device_id = p_device_id;
    elsif p_action = 'activate' then
        v_duration := case p_period
            when '1_day' then interval '1 day'
            when '7_days' then interval '7 days'
            when '1_month' then interval '1 month'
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
        where l.device_id = p_device_id;
    else
        raise exception 'invalid_action' using errcode = '22023';
    end if;

    return query
    select l.device_id, l.status, l.expires_at
    from public.device_licenses as l
    where l.device_id = p_device_id;
end;
$$;

revoke all on public.device_licenses from anon, authenticated;
revoke all on public.activation_admins from anon, authenticated;
revoke all on function public.register_device(uuid) from public;
revoke all on function public.get_device_activation(uuid) from public;
revoke all on function public.admin_list_devices() from public;
revoke all on function public.admin_set_device_access(uuid, text, text) from public;

grant execute on function public.register_device(uuid) to anon, authenticated;
grant execute on function public.get_device_activation(uuid) to anon, authenticated;
grant execute on function public.admin_list_devices() to authenticated;
grant execute on function public.admin_set_device_access(uuid, text, text) to authenticated;
