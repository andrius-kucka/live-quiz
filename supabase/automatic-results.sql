-- Apply once to an existing project initialized with setup.sql.
create or replace function quiz_private.reveal_if_ready(p_code text) returns void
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

create or replace function public.quiz_submit_answer(p_code text, p_question_id integer, p_choice integer) returns void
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

create or replace function public.quiz_game_state(p_code text) returns jsonb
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
