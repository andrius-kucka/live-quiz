export function participantLink(pageUrl, code) {
  const url = new URL(pageUrl);
  url.search = "";
  url.hash = "";
  url.searchParams.set("mode", "join");
  url.searchParams.set("code", code);
  return url.href;
}

export function shouldResumeRoom(savedRoom, savedRole, mode, inviteCode) {
  return Boolean(savedRoom && (!mode || savedRole === mode)
    && (!inviteCode || savedRoom === inviteCode));
}
