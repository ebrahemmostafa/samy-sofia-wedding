-- Samy & Sofia wedding: RSVP storage
-- Run once in your Supabase project: Dashboard -> SQL Editor -> New query -> paste -> Run.
--
-- How access works:
--   * Guests never touch the table directly. The invitation calls submit_rsvp(),
--     which validates the answer and inserts it.
--   * rsvp.html calls get_rsvps(passcode). The passcode is checked here, on the
--     server, against a hash kept in the private schema, so it is not in the
--     website's code or in this file.
--   * Row Level Security is on with no policies, so the public (anon) key cannot
--     read, change or delete rows any other way.

create table if not exists public.rsvps (
  id                   uuid primary key default gen_random_uuid(),
  created_at           timestamptz not null default now(),
  full_name            text not null check (char_length(full_name) between 1 and 120),
  email                text check (email is null or char_length(email) <= 200),
  attendance           text not null check (attendance in ('yes', 'no')),
  guest_count          int  not null default 1 check (guest_count between 0 and 20),
  dietary_requirements text check (dietary_requirements is null or char_length(dietary_requirements) <= 500),
  message              text check (message is null or char_length(message) <= 2000),
  song_request         text check (song_request is null or char_length(song_request) <= 300)
);
alter table public.rsvps add column if not exists song_request text
  check (song_request is null or char_length(song_request) <= 300);

alter table public.rsvps enable row level security;
revoke all on table public.rsvps from anon, authenticated;

-- Failed passcode attempts, used to slow down guessing.
create table if not exists public.rsvp_passcode_attempts (
  id         bigint generated always as identity primary key,
  created_at timestamptz not null default now()
);
alter table public.rsvp_passcode_attempts enable row level security;
revoke all on table public.rsvp_passcode_attempts from anon, authenticated;

-- Called by the invitation's RSVP form.
drop function if exists public.submit_rsvp(text, text, text, text, text, int, text);
create or replace function public.submit_rsvp(
  p_full_name   text,
  p_email       text default null,
  p_attendance  text default 'yes',
  p_dietary     text default null,
  p_message     text default null,
  p_guest_count int  default 1,
  p_website     text default '',  -- hidden honeypot field; bots fill it, people don't
  p_song        text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  if coalesce(p_website, '') <> '' then
    return null;  -- silently ignore bots
  end if;
  if p_full_name is null or btrim(p_full_name) = '' then
    raise exception 'Please enter your name.';
  end if;

  insert into public.rsvps (full_name, email, attendance, guest_count, dietary_requirements, message, song_request)
  values (
    left(btrim(p_full_name), 120),
    nullif(left(btrim(coalesce(p_email, '')), 200), ''),
    case when p_attendance = 'no' then 'no' else 'yes' end,
    least(greatest(coalesce(p_guest_count, 1), 0), 20),
    nullif(left(btrim(coalesce(p_dietary, '')), 500), ''),
    nullif(left(btrim(coalesce(p_message, '')), 2000), ''),
    nullif(left(btrim(coalesce(p_song, '')), 300), '')
  )
  returning id into v_id;

  return v_id;
end;
$$;

-- Private settings: the rsvp.html passcode is stored only as a bcrypt hash and
-- is never written in this file. Set it once with (replace the digits):
--   insert into private.rsvp_settings (id, passcode_hash)
--   values (1, extensions.crypt('YOUR-PASSCODE', extensions.gen_salt('bf')))
--   on conflict (id) do update set passcode_hash = excluded.passcode_hash;
create extension if not exists pgcrypto with schema extensions;
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
create table if not exists private.rsvp_settings (
  id            int primary key default 1 check (id = 1),
  passcode_hash text not null
);
alter table private.rsvp_settings enable row level security;

-- Called by rsvp.html. Returns {"ok": true, "rows": [...]} when the passcode is right,
-- otherwise {"ok": false, "error": "..."}. It returns instead of raising an error so
-- that failed attempts stay recorded for the lockout.
drop function if exists public.get_rsvps(text);
create or replace function public.get_rsvps(p_passcode text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_hash text;
begin
  -- More than 20 wrong tries in 10 minutes locks the page for a while.
  if (select count(*) from public.rsvp_passcode_attempts
      where created_at > now() - interval '10 minutes') >= 20 then
    return jsonb_build_object('ok', false, 'error', 'Too many attempts. Try again in a few minutes.');
  end if;

  select passcode_hash into v_hash from private.rsvp_settings where id = 1;
  if v_hash is null or p_passcode is null or extensions.crypt(p_passcode, v_hash) <> v_hash then
    insert into public.rsvp_passcode_attempts default values;
    delete from public.rsvp_passcode_attempts where created_at < now() - interval '1 day';
    return jsonb_build_object('ok', false, 'error', 'Wrong passcode.');
  end if;

  return jsonb_build_object('ok', true, 'rows', coalesce(
    (select jsonb_agg(to_jsonb(r) order by r.created_at desc) from public.rsvps r), '[]'::jsonb));
end;
$$;

revoke all on function public.submit_rsvp(text, text, text, text, text, int, text, text) from public;
grant execute on function public.submit_rsvp(text, text, text, text, text, int, text, text) to anon, authenticated;

revoke all on function public.get_rsvps(text) from public;
grant execute on function public.get_rsvps(text) to anon, authenticated;
