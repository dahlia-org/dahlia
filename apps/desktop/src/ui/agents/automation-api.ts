import type { Client } from "../../contract/api";
import type { ModelChoice } from "../../contract/provider";

export type DestinationLabel=(choice:ModelChoice)=>string;

export type AutomationAPI=Pick<Client,"agentProfile"|"agentModels"|"personalSchedules"|"changePersonalSchedule"|"savePersonalSchedule"|
  "inbox"|"schedule"|"saveReminder"|"cancelReminder"|"changeSchedule"|"previewCron"|"reviewDocument"|"saveReviewDocument"|
  "intakeSources"|"intakeConnections"|"models"|"saveIntake"|"changeIntake"|"intakeHistory"|"intakeToolCalls"|"intakeToolDetails"|
  "clearIntakeToolDetails"|"assignIntake"|"intakeConnectors">;
