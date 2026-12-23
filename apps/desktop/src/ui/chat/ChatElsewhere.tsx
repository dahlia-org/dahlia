import { AppWindow, ArrowUpRight, PanelLeftOpen, SquarePen } from "lucide-react";
import { useNewChatTarget } from "./NewChatCommands";
import { translate } from "../language";
import { useThreadShelf, type ThreadShelf } from "./thread-shelf";

type Props=ThreadShelf & {focus:()=>void;reclaim:()=>void};

export function ChatElsewhere({focus,reclaim,...shelf}:Props) {
  useThreadShelf(shelf);
  const agent=shelf.target.scope==="agent";
  const start=useNewChatTarget(shelf.open,shelf.disabled || agent);
  const draft=shelf.drafts.items.find(row=>row.thread===shelf.drafts.current);
  return <section className="details chat chat-elsewhere">
    <AppWindow aria-hidden="true"/>
    <h2><bdi>{shelf.selected?.title || draft?.preview || translate("新しい会話")}</bdi></h2>
    <p>{translate("この会話は別ウィンドウで開いています。")}</p>
    <div className="actions">
      <button className="primary" onClick={focus}><ArrowUpRight/>{translate("ウィンドウを表示")}</button>
      <button onClick={reclaim}><PanelLeftOpen/>{translate("メインに戻す")}</button>
    </div>
    {!agent && <button className="quiet" onClick={start} disabled={shelf.disabled} aria-description={translate("新しい会話 (⇧⌘N)")}><SquarePen/>{translate("新しい会話")}</button>}
  </section>;
}
