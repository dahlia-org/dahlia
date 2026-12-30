export type AgentTurn="notice"|"greeting";
export type ThreadOrigin="request"|"answer"|"notice";
export type HistoryMessage={
  role:"user"|"assistant"; body:string; created:number; agentTurn?:AgentTurn; threadOrigin?:ThreadOrigin;
};
