type Conversation="home"|{thread:string};
export type AutomationRoute={runsIn:"new"|Conversation; resultsTo:"task"|"inbox"|"none"|Conversation};

function conversation(value:Conversation):Conversation {
  if (value==="home") return value;
  if (!value || typeof value.thread!=="string" || !value.thread.trim() || value.thread.length>128) throw new Error("会話を確認してください。");
  return {thread:value.thread};
}

export function normalizeRoute({runsIn,resultsTo}:AutomationRoute):AutomationRoute {
  return {runsIn:runsIn==="new" ? runsIn : conversation(runsIn),
    resultsTo:resultsTo==="task" || resultsTo==="inbox" || resultsTo==="none" ? resultsTo : conversation(resultsTo)};
}
