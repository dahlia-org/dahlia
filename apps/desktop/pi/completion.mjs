export function modelFailure(reason) {
  return {modelFailure:reason};
}

function failureReason(status,message="") {
  status ??= Number(message.match(/^(?:HTTP (?:error )?)?(\d{3})\b/i)?.[1]);
  if (status===401) return "signIn";
  if (status===403) return "forbidden";
  if (status===404) return "unavailable";
  if (status===429) return "limited";
  if (status===400 || status===422) return "invalidRequest";
  if (status>=500 && status<600) return "service";
  if (/no api key|invalid api key/i.test(message)) return "signIn";
  if (/connection error|network error|fetch failed|unable to connect|timed out/i.test(message)) return "network";
  return "generation";
}

export async function completePrompt(session,request,images) {
  let status;
  const onResponse=session.agent.onResponse;
  session.agent.onResponse=(response,model)=>{
    status=response.status;
    return onResponse?.(response,model);
  };
  try {
    await session.prompt(request.prompt,{expandPromptTemplates:false,images});
  } catch (error) {
    if (error?.name==="AbortError" || session.messages.at(-1)?.stopReason==="aborted") throw error;
    if (error?.status===401 || /^(?:No API key (?:found )?for |Authentication failed for ")/i.test(error?.message)) {
      return modelFailure("signIn");
    }
    if (request.stream && (status>=400 || error?.status>=400)) return modelFailure(failureReason(status ?? error.status));
    throw error;
  } finally { session.agent.onResponse=onResponse; }
  const last = session.messages.at(-1);
  if (last?.stopReason==="aborted") throw new Error("Cancelled");
  if (last?.role!=="assistant") throw new Error("Missing model response");
  if (last.stopReason==="stop") return last.content.filter(part=>part.type==="text").map(part=>part.text).join("\n");
  if (last.stopReason==="length") return modelFailure("generation");
  if (last.stopReason!=="error") throw new Error("Unexpected session state");
  return modelFailure(failureReason(status,last.errorMessage));
}
