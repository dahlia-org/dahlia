import { translate } from "../language";

export function Unread({count = 0}: {count?: number}) {
  return count > 0 ? <span className="agent-count" aria-label={translate("未読 {0} 件", count)}>{count}</span> : null;
}
