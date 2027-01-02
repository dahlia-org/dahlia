import type { Message } from "../../contract/assistant";
import type { ThreadOrigin } from "../../contract/thread-runs";
import { translate } from "../language-core";

export function isOwnMessage(message:Pick<Message,"role"|"threadOrigin"|"agentTurn">) {
  return message.role==="user" && !message.threadOrigin && !message.agentTurn;
}

export function threadOriginLabel(origin:ThreadOrigin) {
  if (origin==="notice") return translate("他の会話からの結果");
  return translate(origin==="request" ? "他の会話からの依頼" : "依頼への回答");
}
