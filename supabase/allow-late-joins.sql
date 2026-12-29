-- Apply once to a project previously initialized with the original setup.sql.
create or replace function public.quiz_join_game(p_code text, p_nickname text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_game quiz_private.games%rowtype;
  v_name text := pg_catalog.btrim(p_nickname);
begin
  if auth.uid() is null then raise exception 'Please sign in first'; end if;
  if v_name is null or pg_catalog.char_length(v_name) not between 1 and 24 then
    raise exception 'Nickname must be between 1 and 24 characters';
  end if;
  select * into v_game from quiz_private.games where code = p_code for update;
  if not found then raise exception 'Room not found'; end if;
  if v_game.host_id = auth.uid() then raise exception 'The host cannot join as a player in the same browser'; end if;
  if exists (select 1 from quiz_private.players where game_code = p_code and user_id = auth.uid()) then
    return;
  end if;
  if v_game.phase = 'finished' then raise exception 'This game has already ended'; end if;
  insert into quiz_private.players (game_code, user_id, nickname) values (p_code, auth.uid(), v_name);
exception when unique_violation then
  raise exception 'That nickname is already in use in this room';
end;
$$;
