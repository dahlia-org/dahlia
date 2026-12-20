import Electrobun, { BrowserView, BrowserWindow, Utils } from "electrobun/bun";
import { homedir } from "node:os";
import { resolve } from "node:path";
import type { API } from "../contract/api";
import { Media } from "../platform/media";
import { withDataDirectory } from "../storage/directory";
import { Store } from "../storage/store";
import { Meetings } from "./meetings";

const store = withDataDirectory(homedir(), root => new Store(root));
const meetings = new Meetings(store, new Media(resolve("MeetingAudio")), id => {
  try { rpc.send.changed({ id }); } catch { /* A closed view can reload durable state. */ }
});

const rpc = BrowserView.defineRPC<API>({
  handlers: {
    requests: {
      state: ({ id }) => meetings.state(id),
      draft: () => meetings.newDraft(),
      edit: edit => meetings.edit(edit),
      recover: ({ workspace, page }) => store.recover(workspace, page),
      cancel: ({recording}) => meetings.cancel(recording),
      record: ({ id }) => meetings.record(id),
      stop: ({ recording }) => meetings.stop(recording),
      transcribe: ({ id, recording }) => meetings.transcribe(id, recording),
      lines: ({ id, revision, cursor }) => store.lines(id, revision, cursor),
      capture: ({ id }) => meetings.capture(id),
      image: ({ id, shot }) => store.image(id, shot),
    },
  },
});

// Hold the SQLite lock until the helper has closed its files and finish() indexed them.
Electrobun.events.on("before-quit", event => {
  const pending = meetings.shutdown();
  if (!pending) return;
  event.response = {allow:false};
  void pending.then(() => Utils.quit());
});

new BrowserWindow({
  title: "",
  titleBarStyle: "hiddenInset",
  frame: { x: 160, y: 120, width: 1000, height: 680 },
  url: "views://main/index.html",
  navigationRules: JSON.stringify(["^*", "views://main/*"]),
  rpc,
});
