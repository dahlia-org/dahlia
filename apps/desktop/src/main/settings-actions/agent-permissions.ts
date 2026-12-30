import { allowsAgentTool, availableMeetingTools, restrictedTools } from "../../contract/agent-tools";
import type { AgentPreference } from "../../storage/preferences";
import type { Setting } from "./setting";

export function agentPermissions(agent:AgentPreference):Setting[] {
  const {packageTools,workerDenied,smartRouting} = agent;
  const common = {page:"agent",agent,applies:"agent"} as const;
  const policy = restrictedTools(packageTools,workerDenied);
  const meetingTools = availableMeetingTools(policy);
  const packageRule = "Package rules apply to chats and workers. Counts only; meetingTools lists eligible chat reads, not granted access.";
  return [
    {...common,id:"agent.smartRouting",label:{ja:"モデルのスマートルーティング",en:"Smart model routing"},
      value:smartRouting,defaultValue:true,terms:"モデル選択 タスク worker model selection",
      reason:allowsAgentTool(policy,"thread_launch") ? "Only the user can change task routing." : "Tool restrictions block new worker requests."},
    {...common,id:"agent.allowedTools",label:{ja:"パッケージの許可リスト",en:"Bot and worker allowed tools"},
      terms:"ツール パッケージ allowlist package",value:packageTools?.allowed?.length ?? "unrestricted",meetingTools,
      reason:`${packageRule} An absent allowlist is unrestricted; an empty list permits nothing.`},
    {...common,id:"agent.disallowedTools",label:{ja:"パッケージの禁止リスト",en:"Bot and worker disallowed tools"},
      terms:"ツール パッケージ denied package",value:packageTools?.denied.length ?? 0,meetingTools,reason:packageRule},
    {...common,id:"agent.workerDeniedTools",label:{ja:"ツール",en:"Tools"},
      terms:"Bot のツール Bot tools 禁止パターン 会議の読み取り 単発タスク meeting access blocked patterns",value:workerDenied?.length ?? "unavailable",
      meetingTools,reason:workerDenied===null ? "Invalid agent restrictions. Reset them in Agent settings."
        : "Count of local blocks. meetingTools lists eligible chat reads. Tasks may have additional package restrictions and require separate consent."},
  ];
}
