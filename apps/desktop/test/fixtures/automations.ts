import type { AutomationAPI } from "../../src/ui/agents/automation-api";

export const automationDefaults:Omit<AutomationAPI,"models"|"agentProfile"|"inbox"|"agentModels">={
  personalSchedules:async()=>[],savePersonalSchedule:async()=>{},changePersonalSchedule:async()=>{},
  saveReminder:async()=>"reminder",cancelReminder:async()=>{},schedule:async()=>"schedule",changeSchedule:async()=>{},previewCron:async()=>null,
  reviewDocument:async()=>({body:"",version:null,waiting:0,undelivered:false}),saveReviewDocument:async()=>{throw Error("Unexpected review edit");},
  intakeSources:async()=>[],intakeConnectors:async()=>[],assignIntake:async()=>{},intakeConnections:async()=>({partial:false,connections:[]}),
  saveIntake:async()=>{throw Error("Unexpected intake");},changeIntake:async()=>{},intakeHistory:async()=>[],intakeToolCalls:async()=>[],
  intakeToolDetails:async()=>{throw Error("Unexpected details");},clearIntakeToolDetails:async()=>{},
};
