import { Electroview } from "electrobun/view";
import { createRoot } from "react-dom/client";
import type { API, MeetingPage } from "../contract/api";
import { App } from "../ui/App";

const changes = new EventTarget();
const rpc = Electroview.defineRPC<API>({
  maxRequestTime: 300_000,
  handlers: { messages: { changed: () => changes.dispatchEvent(new Event("changed")) } },
});
new Electroview({ rpc });
const root = createRoot(document.getElementById("root")!);

async function open() {
  try {
    const { workspace } = await rpc.request.state({});
    const key = "pending-edit:" + workspace;
    const saved = localStorage.getItem(key);
    if (saved) {
      let page: MeetingPage | undefined;
      try {
        page = JSON.parse(saved) as MeetingPage;
        await rpc.request.recover({workspace, page});
      } catch (error) {
        root.render(<section>
          <p role="alert">未保存の編集を復元できませんでした。{String(error)}</p>
          {page && typeof page.title === "string" && typeof page.note === "string" ?
            <form onSubmit={event => {
              event.preventDefault();
              const data = new FormData(event.currentTarget);
              localStorage.setItem(key, JSON.stringify({...page,title:data.get("title"),note:data.get("note")}));
              void open();
            }}>
              <input name="title" aria-label="ミーティング名" defaultValue={page.title} maxLength={120}/>
              <textarea name="note" aria-label="メモ" defaultValue={page.note}/>
              <button>保存を再試行</button>
            </form> : <textarea aria-label="未保存の編集" readOnly defaultValue={saved}/>}
          <button onClick={() => {
            localStorage.setItem(key + ":backup:" + Date.now(), saved);
            localStorage.removeItem(key);
            void open();
          }}>編集を退避して会議を開く</button>
        </section>);
        return;
      }
      localStorage.removeItem(key);
    }
    root.render(<App api={rpc.request} changes={changes}/>);
  } catch (error) {
    root.render(<p role="alert">会議を読み込めませんでした。{String(error)}
      <button onClick={open}>再試行</button></p>);
  }
}
void open();
