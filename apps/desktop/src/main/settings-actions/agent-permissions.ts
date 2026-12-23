import { allowsAgentTool, availableMeetingTools, workerMeetingTools } from "../../contract/agent-tools";
import type { AgentPreference } from "../../storage/preferences";
import type { Setting } from "./setting";

export function agentPermissions(agent:AgentPreference):Setting[] {
  const {packageTools,workerDenied,smartRouting} = agent;
  const common = {page:"agent",agent,applies:"agent"} as const;
  const meetingTools = availableMeetingTools(packageTools);
  const packageRule = "Package rules apply to chats and workers. Counts only; meetingTools lists eligible chat reads, not granted access.";
  return [
    {...common,id:"agent.smartRouting",label:{ja:"モデルのスマートルーティング",en:"Smart model routing"},
      value:smartRouting,defaultValue:true,terms:"モデル選択 タスク worker model selection",
      reason:allowsAgentTool(packageTools,"thread_launch") ? "Only the user can change task routing." : "The package blocks new worker requests."},
    {...common,id:"agent.workerApproval",label:{ja:"ワーカーの承認方法",en:"Worker approval mode"},
      value:agent.workerApproval,defaultValue:"autoReview",terms:"タスク 確認 AI 審査 worker approval mode",
      reason:"Only the user can change the approval ceiling. It grants no additional tools or connections."},
    {...common,id:"agent.allowedTools",label:{ja:"パッケージの許可リスト",en:"Agent and worker allowed tools"},
      terms:"ツール パッケージ allowlist package",value:packageTools?.allowed?.length ?? "unrestricted",meetingTools,
      reason:`${packageRule} An absent allowlist is unrestricted; an empty list permits nothing.`},
    {...common,id:"agent.disallowedTools",label:{ja:"パッケージの禁止リスト",en:"Agent and worker disallowed tools"},
      terms:"ツール パッケージ denied package",value:packageTools?.denied.length ?? 0,meetingTools,reason:packageRule},
    {...common,id:"agent.workerDeniedTools",label:{ja:"ワーカーのツール",en:"Worker denied tools"},
      terms:"禁止パターン 会議の読み取り 単発タスク meeting access blocked patterns",value:workerDenied?.length ?? "unavailable",
      meetingTools:workerMeetingTools(packageTools,workerDenied),reason:workerDenied===null ? "Invalid worker restrictions. Reset them in Agent settings."
        : "Count of local blocks. meetingTools lists one-off reads eligible after all package and worker blocks. Each task needs separate consent."},
  ];
}
