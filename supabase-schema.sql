-- Wiki Race backend: profiles (Elo), matches, and the record_match RPC.
-- Run once in the Supabase SQL Editor for the wiki-race project.
-- Auth redirect URLs (Authentication -> URL Configuration):
--   Site URL: https://wiki-race-me.vercel.app
--   Redirect URLs: https://wiki-race-me.vercel.app/**, https://wiki-race-nathan.vercel.app/**

create table if not exists public.profiles (
  id uuid primary key,
  display_name text not null,
  rating int not null default 1200,
  wins int not null default 0,
  games int not null default 0,
  created_at timestamptz not null default now()
);
create table if not exists public.matches (
  match_key text primary key,
  winner uuid not null references public.profiles(id),
  loser uuid not null references public.profiles(id),
  winner_ms int,
  loser_ms int,
  start_title text,
  target_title text,
  winner_delta int,
  loser_delta int,
  created_at timestamptz not null default now()
);
alter table public.profiles enable row level security;
alter table public.matches enable row level security;
drop policy if exists "profiles read" on public.profiles;
create policy "profiles read" on public.profiles for select using (true);
drop policy if exists "profiles insert own" on public.profiles;
create policy "profiles insert own" on public.profiles for insert with check (auth.uid() = id);
drop policy if exists "matches read" on public.matches;
create policy "matches read" on public.matches for select using (true);
create or replace function public.record_match(
  p_match_key text, p_winner uuid, p_loser uuid,
  p_winner_ms int, p_loser_ms int, p_start_title text, p_target_title text
) returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  w profiles%rowtype; l profiles%rowtype;
  exp_w float; dw int; dl int; existing matches%rowtype;
begin
  if auth.uid() is not null and auth.uid() not in (p_winner, p_loser) then
    raise exception 'caller must be a match participant';
  end if;
  select * into existing from matches where match_key = p_match_key;
  if found then
    return jsonb_build_object('already', true, 'winner', existing.winner, 'loser', existing.loser,
      'winner_rating', (select rating from profiles where id = existing.winner),
      'loser_rating', (select rating from profiles where id = existing.loser),
      'winner_delta', existing.winner_delta, 'loser_delta', existing.loser_delta);
  end if;
  select * into w from profiles where id = p_winner for update;
  select * into l from profiles where id = p_loser for update;
  if w.id is null or l.id is null then raise exception 'profile missing'; end if;
  exp_w := 1.0 / (1.0 + power(10.0, (l.rating - w.rating) / 400.0));
  dw := round(32 * (1 - exp_w));
  dl := round(32 * (0 - (1 - exp_w)));
  update profiles set rating = rating + dw, wins = wins + 1, games = games + 1 where id = p_winner;
  update profiles set rating = rating + dl, games = games + 1 where id = p_loser;
  insert into matches(match_key, winner, loser, winner_ms, loser_ms, start_title, target_title, winner_delta, loser_delta)
  values (p_match_key, p_winner, p_loser, p_winner_ms, p_loser_ms, p_start_title, p_target_title, dw, dl);
  return jsonb_build_object('already', false, 'winner', p_winner, 'loser', p_loser,
    'winner_rating', w.rating + dw, 'loser_rating', l.rating + dl, 'winner_delta', dw, 'loser_delta', dl);
end $$;
grant execute on function public.record_match(text, uuid, uuid, int, int, text, text) to authenticated;
