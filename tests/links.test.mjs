import assert from "node:assert/strict";
import test from "node:test";
import { participantLink, shouldResumeRoom } from "../links.mjs";

test("participant links include the room code without host parameters", () => {
  assert.equal(
    participantLink("https://example.com/live-quiz/?mode=host#game", "012345"),
    "https://example.com/live-quiz/?mode=join&code=012345",
  );
});

test("a participant invitation does not resume a host or a different room", () => {
  assert.equal(shouldResumeRoom("123456", "host", "join", "123456"), false);
  assert.equal(shouldResumeRoom("123456", "join", "join", "654321"), false);
  assert.equal(shouldResumeRoom("123456", "join", "join", "123456"), true);
  assert.equal(shouldResumeRoom("123456", null, null, null), true);
});
