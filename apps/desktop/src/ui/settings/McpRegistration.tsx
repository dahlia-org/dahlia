import { useEffect, useState } from "react";
import { Check, Copy } from "lucide-react";
import type { McpClient } from "../../contract/mcp-registration";
import type { McpConfigRequest } from "../../contract/preferences";
import type { RequestClient } from "../../contract/request";
import { translate } from "../language";

export type RegistrationClient = RequestClient<McpConfigRequest>;

export function McpRegistration({api, client, write}: {api: RegistrationClient; client: McpClient; write: boolean}) {
  const [config, setConfig] = useState<McpConfigRequest["mcpConfig"]["response"]>();
  const [error, setError] = useState("");
  const [copy, setCopy] = useState<"idle" | "busy" | "done">("idle");
  useEffect(() => {
    let current = true;
    void api.mcpConfig({client, write}).then(result => {
      if (current) setConfig(result);
    }).catch(reason => { if (current) setError(String(reason)); });
    return () => { current = false; };
  }, [api, client, write]);

  async function copyRegistration() {
    setCopy("busy");
    setError("");
    try {
      const result = await api.mcpConfig({client, write, copy: true});
      setConfig(result);
      setCopy("done");
    } catch (reason) {
      setCopy("idle");
      setError(String(reason));
    }
  }

  return <>
    <button type="button" disabled={!config || copy === "busy"} onClick={copyRegistration} aria-live="polite">
      {copy === "done" ? <><Check/>{translate("コピーしました")}</> : <><Copy/>{translate("コピー")}</>}
    </button>
    {config && <textarea aria-label={translate("MCP クライアント設定")} readOnly spellCheck={false}
      rows={client === "mcp.json" ? 6 : 4} value={config.registration}/>}
    {(error || config?.error) && <small role="alert">{error || config?.error}</small>}
    <small>{client === "mcp.json" ? translate("信頼するクライアントの MCP 設定に追加してください。")
      : translate("ターミナルでコマンドを実行し、クライアントを再起動してください。")}</small>
  </>;
}
