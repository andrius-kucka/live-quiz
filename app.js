const notice = document.querySelector("#notice");
const home = document.querySelector("#home");
const game = document.querySelector("#game");
const hostForm = document.querySelector("#host-form");
const joinForm = document.querySelector("#join-form");

let client;
let roomCode;
let latestState;
let lastRendered = "";
let pollTimer;
let busy = false;
let clockOffset = 0;
let refreshSequence = 0;
let pollError = false;

function showError(message) {
  notice.textContent = message;
  notice.hidden = false;
}

function clearError() {
  notice.hidden = true;
  notice.textContent = "";
}

function element(tag, text, className) {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  if (className) node.className = className;
  return node;
}

function button(text, action, className) {
  const node = element("button", text, className);
  node.type = "button";
  node.addEventListener("click", action);
  return node;
}

async function rpc(name, args = {}) {
  const { data, error } = await client.rpc(name, args);
  if (error) throw new Error(error.message);
  return data;
}

async function runAction(action) {
  if (busy) return;
  busy = true;
  document.querySelectorAll("button").forEach((item) => { item.disabled = true; });
  try {
    clearError();
    await action();
    await refresh();
  } catch (error) {
    showError(error.message);
  } finally {
    busy = false;
    document.querySelectorAll("button").forEach((item) => { item.disabled = false; });
  }
}

function leaderboard(players, finished) {
  const panel = element("div", undefined, "panel");
  panel.append(element("h2", "Standings"));
  if (!players.length) {
    panel.append(element("p", "No players have joined yet.", "muted"));
    return panel;
  }
  const list = element("ol");
  for (const player of players) {
    const item = element("li");
    const detail = finished ? `${player.nickname} (${player.correct} correct / ${player.answered} answered)` : player.nickname;
    item.append(element("span", detail), element("span", `${player.score} pts`, "score"));
    list.append(item);
  }
  panel.append(list);
  return panel;
}

function leaveRoom() {
  sessionStorage.removeItem("quizRoom");
  clearTimeout(pollTimer);
  roomCode = undefined;
  latestState = undefined;
  lastRendered = "";
  game.hidden = true;
  home.hidden = false;
  clearError();
}

function render(state) {
  const heading = element("div", undefined, "game-heading");
  heading.append(
    element("h1", state.phase === "finished" ? "Final results" : "Game room"),
    element("span", `ROOM ${state.code}`, "room"),
  );
  const panel = element("div", undefined, "panel");

  if (state.phase === "waiting") {
    panel.append(element("h2", state.host ? "Your room is ready" : "You're in!"));
    panel.append(element("p", state.host
      ? "Share the room code with players. Start when everyone has joined."
      : "Wait for the host to start the quiz.", "muted"));
    if (state.host) panel.append(button("Start quiz", () => hostAction("start")));
  } else if (state.phase === "question") {
    panel.append(element("p", `Question ${state.question.id}`, "eyebrow"));
    panel.append(element("h2", state.question.prompt));
    const timer = element("p", "", "muted");
    timer.id = "timer";
    panel.append(timer);
    if (state.host) {
      panel.append(element("p", `${state.answer_count} of ${state.players.length} players answered.`, "muted"));
      panel.append(button("Reveal answer", () => hostAction("reveal")));
    } else if (state.answered) {
      panel.append(element("p", "Answer submitted. Wait for the host to reveal the results."));
    } else {
      const answers = element("div", undefined, "answers");
      state.question.choices.forEach((choice, index) => {
        answers.append(button(choice, () => runAction(() => rpc("quiz_submit_answer", {
          p_code: roomCode, p_question_id: state.question.id, p_choice: index,
        })), "answer"));
      });
      panel.append(answers);
    }
  } else if (state.phase === "results") {
    panel.append(element("h2", "Correct answer"));
    panel.append(element("p", state.question.choices[state.correct_choice]));
    panel.append(element("p", `${state.answer_count} of ${state.players.length} players answered.`, "muted"));
    if (state.host) panel.append(button("Next", () => hostAction("next")));
    else panel.append(element("p", "Waiting for the host to continue.", "muted"));
  } else {
    panel.append(element("h2", "Thanks for playing!"));
    panel.append(element("p", "Final scores are below.", "muted"));
  }

  const leave = button(state.phase === "finished" ? "Back to home" : "Leave room", () => {
    if (state.host && state.phase !== "finished" && !window.confirm("Leave this room? You will no longer be able to control it from this tab.")) return;
    leaveRoom();
  });
  leave.className = "leave";
  game.replaceChildren(heading, panel, leaderboard(state.players, state.phase === "finished"), leave);
  updateTimer();
}

function updateTimer() {
  const timer = document.querySelector("#timer");
  if (!timer || !latestState?.started_at) return;
  const ends = Date.parse(latestState.started_at) + latestState.duration_seconds * 1000;
  const seconds = Math.max(0, Math.ceil((ends - (Date.now() + clockOffset)) / 1000));
  timer.textContent = seconds ? `${seconds} seconds remaining` : "Time is up. Waiting for the host.";
  if (!seconds) document.querySelectorAll(".answer").forEach((item) => { item.disabled = true; });
}

async function refresh() {
  if (!roomCode) return;
  const code = roomCode;
  const sequence = ++refreshSequence;
  const state = await rpc("quiz_game_state", { p_code: code });
  if (roomCode !== code || sequence !== refreshSequence) return;
  latestState = state;
  clockOffset = Date.parse(state.server_time) - Date.now();
  const { server_time, ...renderState } = state;
  const signature = JSON.stringify(renderState);
  if (signature !== lastRendered) {
    lastRendered = signature;
    render(state);
  }
}

async function poll() {
  if (!roomCode) return;
  try {
    await refresh();
    if (pollError) clearError();
    pollError = false;
  } catch (error) {
    showError(`Could not update the game: ${error.message}. Retrying...`);
    pollError = true;
  } finally {
    if (roomCode) pollTimer = setTimeout(poll, 2000);
  }
}

async function enterRoom(code) {
  roomCode = code;
  sessionStorage.setItem("quizRoom", code);
  home.hidden = true;
  game.hidden = false;
  lastRendered = "";
  game.replaceChildren(
    element("h1", `Room ${code}`),
    element("p", "Connecting to the game...", "muted"),
    button("Back to home", leaveRoom, "leave"),
  );
  clearTimeout(pollTimer);
  try {
    await refresh();
  } finally {
    if (roomCode === code) pollTimer = setTimeout(poll, 2000);
  }
}

function hostAction(action) {
  return runAction(() => rpc("quiz_host_action", { p_code: roomCode, p_action: action }));
}

hostForm.addEventListener("submit", (event) => {
  event.preventDefault();
  runAction(async () => {
    const code = await rpc("quiz_create_game");
    await enterRoom(code);
  });
});

joinForm.addEventListener("submit", (event) => {
  event.preventDefault();
  runAction(async () => {
    const code = document.querySelector("#room-code").value.trim();
    const nickname = document.querySelector("#nickname").value.trim();
    await rpc("quiz_join_game", { p_code: code, p_nickname: nickname });
    await enterRoom(code);
  });
});

setInterval(updateTimer, 250);

async function initialize() {
  const { supabaseUrl, supabasePublishableKey } = window.QUIZ_CONFIG ?? {};
  if (!supabaseUrl || !supabasePublishableKey) {
    showError("Supabase is not configured yet. Follow the setup instructions in the README.");
    hostForm.querySelector("button").disabled = true;
    joinForm.querySelector("button").disabled = true;
    return;
  }
  try {
    const { createClient } = await import("https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm");
    client = createClient(supabaseUrl, supabasePublishableKey);
    const { data: { session }, error } = await client.auth.getSession();
    if (error) throw error;
    if (!session) {
      const result = await client.auth.signInAnonymously();
      if (result.error) throw result.error;
    }
    hostForm.querySelector("button").disabled = false;
    joinForm.querySelector("button").disabled = false;
    const savedRoom = sessionStorage.getItem("quizRoom");
    if (savedRoom) {
      try {
        await enterRoom(savedRoom);
      } catch (error) {
        showError(`Could not update the game: ${error.message}. Retrying...`);
        pollError = true;
      }
    }
  } catch (error) {
    showError(`Could not start the app: ${error.message}`);
    hostForm.querySelector("button").disabled = true;
    joinForm.querySelector("button").disabled = true;
  }
}

initialize();
