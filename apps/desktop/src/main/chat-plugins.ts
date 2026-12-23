import { pluginLimit, pluginSource, type PluginChatRequests, type PluginPackage, type PluginSettingsRequests, type PluginSource } from "../contract/chat-plugins";
import type { Handlers } from "../contract/request";
import { validatePlugin, type ChatPlugins } from "../storage/chat-plugins";

type Download = (source:PluginSource, signal:AbortSignal) => Promise<PluginPackage>;
type Preview = { id:string; source:string; controller:AbortController; contents?:PluginPackage };

export function chatPlugins(store:ChatPlugins, download:Download, changed:()=>void) {
  let preview:Preview | undefined;
  const expired = "プラグインの確認をやり直してください。";

  function cancel() {
    const pending = preview;
    preview = undefined;
    pending?.controller.abort();
  }

  const settings:Handlers<PluginSettingsRequests> = {
    chatPlugins: () => store.list(),
    async inspectPlugin({id, source}) {
      if (typeof id !== "string" || !id || id.length > 80 || preview?.id === id) throw new Error(expired);
      const parsed = pluginSource(source);
      if (store.count() >= pluginLimit) throw new Error("プラグインは32件までです。");
      if (store.list().some(item => item.source === source.trim())) throw new Error("同じプラグインが追加されています。");
      cancel();
      const pending:Preview = {id, source:source.trim(), controller:new AbortController()};
      preview = pending;
      try {
        const contents = await download(parsed, pending.controller.signal);
        if (preview !== pending) throw new Error(expired);
        validatePlugin(contents);
        if (store.list().some(item => item.name === contents.name)) throw new Error("同じプラグインが追加されています。");
        pending.contents = contents;
        return contents;
      } catch (error) {
        if (preview === pending) cancel();
        throw error;
      }
    },
    cancelPlugin({id}) { if (preview?.id === id) cancel(); },
    installPlugin({id}) {
      if (!preview?.contents || id !== preview.id) throw new Error(expired);
      const result = store.install(preview.source, preview.contents);
      cancel();
      changed();
      return result;
    },
    changePlugin({id, action, expected}) {
      const result = store.change(id, action, expected);
      changed();
      return result;
    },
  };
  const chat:Handlers<PluginChatRequests> = {
    pluginCommands: () => store.commands(),
    pluginText: ({id}) => store.text(id),
  };
  return {settings, chat, shutdown:cancel, get busy() { return !!preview && !preview.contents; }};
}
