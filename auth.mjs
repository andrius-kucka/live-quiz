export async function ensureSession(client) {
  const { data: { session }, error } = await client.auth.getSession();
  if (error) throw error;
  if (session?.access_token) return session;

  const result = await client.auth.signInAnonymously();
  if (result.error) throw result.error;
  if (!result.data.session?.access_token) {
    throw new Error("Could not start a player session. Please refresh and try again.");
  }

  const stored = await client.auth.getSession();
  if (stored.error) throw stored.error;
  if (!stored.data.session?.access_token) {
    throw new Error("Could not save your player session. Enable browser storage and try again.");
  }
  return stored.data.session;
}
