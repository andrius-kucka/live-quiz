-- Run once in a new Supabase project's SQL Editor.
create schema quiz_private;
revoke all on schema quiz_private from public, anon, authenticated;

create table quiz_private.questions (
  id integer primary key,
  prompt text not null,
  choices jsonb not null,
  correct_choice integer not null check (correct_choice between 0 and 3)
);

insert into quiz_private.questions (id, prompt, choices, correct_choice) values
  (1, 'Which planet is known as the Red Planet?', '["Venus","Mars","Jupiter","Mercury"]', 1),
  (2, 'What is the capital of Lithuania?', '["Riga","Tallinn","Vilnius","Kaunas"]', 2),
  (3, 'How many players from one basketball team are on the court?', '["Four","Five","Six","Seven"]', 1),
  (4, 'Which ocean is the largest?', '["Atlantic","Indian","Arctic","Pacific"]', 3),
  (5, 'What is the chemical symbol for gold?', '["Ag","Au","Gd","Go"]', 1);

create table quiz_private.games (
  code text primary key,
  host_id uuid not null,
  phase text not null default 'waiting' check (phase in ('waiting', 'question', 'results', 'finished')),
  question_id integer references quiz_private.questions(id),
  started_at timestamptz,
  duration_seconds integer not null default 20 check (duration_seconds > 0),
  created_at timestamptz not null default now()
);

create table quiz_private.players (
  game_code text not null references quiz_private.games(code),
  user_id uuid not null,
  nickname text not null check (char_length(nickname) between 1 and 24),
  primary key (game_code, user_id),
  unique (game_code, nickname)
);

create table quiz_private.answers (
  game_code text not null,
  user_id uuid not null,
  question_id integer not null references quiz_private.questions(id),
  choice integer not null check (choice between 0 and 3),
  points integer not null,
  primary key (game_code, user_id, question_id),
  foreign key (game_code, user_id) references quiz_private.players(game_code, user_id)
);

alter table quiz_private.questions enable row level security;
alter table quiz_private.games enable row level security;
alter table quiz_private.players enable row level security;
alter table quiz_private.answers enable row level security;

revoke all on all tables in schema quiz_private from public, anon, authenticated;

create function quiz_private.reveal_if_ready(p_code text) returns void
language sql set search_path = '' as $$
  update quiz_private.games g
  set phase = 'results'
  where g.code = p_code and g.phase = 'question'
    and (
      pg_catalog.clock_timestamp() >= g.started_at + g.duration_seconds * interval '1 second'
      or (
        exists (select 1 from quiz_private.players p where p.game_code = g.code)
        and not exists (
          select 1 from quiz_private.players p
          where p.game_code = g.code and not exists (
            select 1 from quiz_private.answers a
            where a.game_code = p.game_code and a.user_id = p.user_id and a.question_id = g.question_id
          )
        )
      )
    );
$$;
revoke all on function quiz_private.reveal_if_ready(text) from public, anon, authenticated;

create function public.quiz_create_game() returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_code text;
  v_attempt integer;
begin
  if auth.uid() is null then raise exception 'Please sign in first'; end if;
  for v_attempt in 1..20 loop
    v_code := pg_catalog.lpad(pg_catalog.floor(pg_catalog.random() * 1000000)::text, 6, '0');
    begin
      insert into quiz_private.games (code, host_id) values (v_code, auth.uid());
      return v_code;
    exception when unique_violation then
      null;
    end;
  end loop;
  raise exception 'Unable to create a room; please try again';
end;
$$;

create function public.quiz_join_game(p_code text, p_nickname text) returns void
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

create function public.quiz_host_action(p_code text, p_action text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_game quiz_private.games%rowtype;
  v_next integer;
begin
  select * into v_game from quiz_private.games where code = p_code for update;
  if not found or auth.uid() is null or v_game.host_id <> auth.uid() then
    raise exception 'Only the host can control this game';
  end if;
  if p_action = 'start' and v_game.phase = 'waiting' then
    if not exists (select 1 from quiz_private.players where game_code = p_code) then
      raise exception 'At least one player must join first';
    end if;
    select min(id) into v_next from quiz_private.questions;
    if v_next is null then raise exception 'There are no questions'; end if;
    update quiz_private.games set phase = 'question', question_id = v_next, started_at = pg_catalog.clock_timestamp() where code = p_code;
  elsif p_action = 'reveal' and v_game.phase = 'question' then
    update quiz_private.games set phase = 'results' where code = p_code;
  elsif p_action = 'next' and v_game.phase = 'results' then
    select min(id) into v_next from quiz_private.questions where id > v_game.question_id;
    if v_next is null then
      update quiz_private.games set phase = 'finished' where code = p_code;
    else
      update quiz_private.games set phase = 'question', question_id = v_next, started_at = pg_catalog.clock_timestamp() where code = p_code;
    end if;
  else
    raise exception 'This action is not available now';
  end if;
end;
$$;

create function public.quiz_submit_answer(p_code text, p_question_id integer, p_choice integer) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_game quiz_private.games%rowtype;
  v_correct integer;
  v_elapsed double precision;
  v_points integer;
begin
  select * into v_game from quiz_private.games where code = p_code for update;
  if not found or auth.uid() is null or not exists (
    select 1 from quiz_private.players where game_code = p_code and user_id = auth.uid()
  ) then raise exception 'You are not a player in this room'; end if;
  if v_game.phase <> 'question' or v_game.question_id <> p_question_id then
    raise exception 'This question is no longer accepting answers';
  end if;
  v_elapsed := extract(epoch from (pg_catalog.clock_timestamp() - v_game.started_at));
  if v_elapsed >= v_game.duration_seconds then raise exception 'Time is up'; end if;
  if p_choice is null or p_choice not between 0 and 3 then raise exception 'Invalid answer'; end if;
  select correct_choice into v_correct from quiz_private.questions where id = p_question_id;
  v_points := case when p_choice = v_correct then
    greatest(0, pg_catalog.round(1000 * (1 - v_elapsed / v_game.duration_seconds)))::integer
    else 0 end;
  insert into quiz_private.answers (game_code, user_id, question_id, choice, points)
    values (p_code, auth.uid(), p_question_id, p_choice, v_points);
  perform quiz_private.reveal_if_ready(p_code);
exception when unique_violation then
  raise exception 'You already answered this question';
end;
$$;

create function public.quiz_game_state(p_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_game quiz_private.games%rowtype;
  v_question quiz_private.questions%rowtype;
  v_host boolean;
  v_result jsonb;
begin
  select * into v_game from quiz_private.games where code = p_code for update;
  if not found or auth.uid() is null then raise exception 'Room not found'; end if;
  v_host := v_game.host_id = auth.uid();
  if not v_host and not exists (
    select 1 from quiz_private.players where game_code = p_code and user_id = auth.uid()
  ) then raise exception 'You are not a member of this room'; end if;
  perform quiz_private.reveal_if_ready(p_code);
  select * into v_game from quiz_private.games where code = p_code;
  if v_game.question_id is not null then
    select * into v_question from quiz_private.questions where id = v_game.question_id;
  end if;
  select pg_catalog.jsonb_build_object(
    'code', v_game.code, 'host', v_host, 'phase', v_game.phase,
    'server_time', pg_catalog.clock_timestamp(), 'started_at', v_game.started_at,
    'duration_seconds', v_game.duration_seconds,
    'question', case when v_game.phase in ('question', 'results') then
      pg_catalog.jsonb_build_object('id', v_question.id, 'prompt', v_question.prompt, 'choices', v_question.choices)
      else null end,
    'correct_choice', case when v_game.phase = 'results' then v_question.correct_choice else null end,
    'answered', exists (select 1 from quiz_private.answers where game_code = p_code and user_id = auth.uid() and question_id = v_game.question_id),
    'answer_count', (select count(*) from quiz_private.answers where game_code = p_code and question_id = v_game.question_id),
    'players', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'nickname', x.nickname, 'score', x.score, 'answered', x.answered, 'correct', x.correct
      ) order by x.score desc, x.nickname)
      from (
        select p.nickname, coalesce(sum(a.points), 0) as score,
          count(a.question_id) as answered,
          count(a.question_id) filter (where a.choice = q.correct_choice) as correct
        from quiz_private.players p left join quiz_private.answers a on a.game_code = p.game_code and a.user_id = p.user_id
          and (v_game.phase <> 'question' or a.question_id <> v_game.question_id)
        left join quiz_private.questions q on q.id = a.question_id
        where p.game_code = p_code group by p.user_id, p.nickname
      ) x
    ), '[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$$;

revoke all on function public.quiz_create_game() from public, anon;
revoke all on function public.quiz_join_game(text, text) from public, anon;
revoke all on function public.quiz_host_action(text, text) from public, anon;
revoke all on function public.quiz_submit_answer(text, integer, integer) from public, anon;
revoke all on function public.quiz_game_state(text) from public, anon;
grant execute on function public.quiz_create_game() to authenticated;
grant execute on function public.quiz_join_game(text, text) to authenticated;
grant execute on function public.quiz_host_action(text, text) to authenticated;
grant execute on function public.quiz_submit_answer(text, integer, integer) to authenticated;
grant execute on function public.quiz_game_state(text) to authenticated;
