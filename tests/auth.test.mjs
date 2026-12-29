import assert from "node:assert/strict";
import test from "node:test";
import { ensureSession } from "../auth.mjs";

test("reuses an existing session", async () => {
  const session = { access_token: "existing" };
  const client = {
    auth: {
      getSession: async () => ({ data: { session }, error: null }),
      signInAnonymously: () => { throw new Error("should not sign in"); },
    },
  };
  assert.equal(await ensureSession(client), session);
});

test("creates and verifies a missing session", async () => {
  const session = { access_token: "new" };
  let current = null;
  const client = {
    auth: {
      getSession: async () => ({ data: { session: current }, error: null }),
      signInAnonymously: async () => {
        current = session;
        return { data: { session }, error: null };
      },
    },
  };
  assert.equal(await ensureSession(client), session);
});

test("reports when a new session cannot be stored", async () => {
  const client = {
    auth: {
      getSession: async () => ({ data: { session: null }, error: null }),
      signInAnonymously: async () => ({ data: { session: { access_token: "new" } }, error: null }),
    },
  };
  await assert.rejects(ensureSession(client), /Could not save your player session/);
});

test("propagates sign-in errors", async () => {
  const client = {
    auth: {
      getSession: async () => ({ data: { session: null }, error: null }),
      signInAnonymously: async () => ({ data: { session: null }, error: new Error("Sign-in unavailable") }),
    },
  };
  await assert.rejects(ensureSession(client), /Sign-in unavailable/);
});
