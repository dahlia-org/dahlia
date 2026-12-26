import type { Request } from "./request";

export type PiVariable = { id: string; name: string } & (
  | { secret: true }
  | { secret: false; value: string }
);

export type Harness = "Codex" | "Claude" | "Pi";
export type PiLaunchSettings = { binary?:string; resolvedBinary?:string; managed?:boolean; revision: string; registry: string; variables: PiVariable[] };
export type PiLaunchChange =
  | { action:"managed"; managed:boolean }
  | { action:"binary"; binary:string }
  | { action: "registry"; registry: string }
  | { action: "set"; id?: string; name: string; secret: boolean; value: string }
  | { action: "remove"; id: string };

export type PiLaunchRequests = {
  piLaunchSettings: Request<{harness?:Harness}, PiLaunchSettings>;
  changePiLaunch: Request<{harness?:Harness; revision: string; change: PiLaunchChange}, PiLaunchSettings>;
};

export const managedPiVersion = "1.10.0";
export const piVariableLimit = 32;

export function npmRegistry(value: string) {
  if (typeof value === "string" && !/[\x00-\x1f\x7f]/.test(value)) {
    const trimmed = value.trim();
    if (!trimmed) return "";
    if (trimmed.length <= 2048 && /^https?:\/\/[a-z0-9.\-:[\]]+(?:\/[a-z0-9._~/-]*)?$/i.test(trimmed) && URL.canParse(trimmed)) {
      const url = new URL(trimmed);
      if (url.hostname) return url.href.endsWith("/") ? url.href : `${url.href}/`;
    }
  }
  throw new Error("認証情報やクエリを含まない HTTP または HTTPS のレジストリ URL を入力してください。");
}

const managed = /^(?:HOME|PATH|SHELL|TMPDIR|PWD|OLDPWD|USER|LOGNAME|ENV|IFS|CDPATH|SHLVL|BASH_ENV|ZDOTDIR|SSLKEYLOGFILE|SSL_CERT_FILE|SSL_CERT_DIR|(?:HTTP|HTTPS|ALL|NO)_PROXY|PROXY|NODE|BUN|__PROTO__|CONSTRUCTOR|PROTOTYPE)$|^(?:PI|DAHLIA|BUN|NODE|DYLD|LD|XPC|XDG|NPM|ELECTROBUN|OPENAI|ANTHROPIC|DATABRICKS|AWS|AZURE|GOOGLE|GEMINI|OTEL|SENTRY|CURL|GIT|SSH)_/i;

export function piVariableName(value: string,harness:Harness="Pi") {
  const name = typeof value === "string" ? value.trim() : "";
  if (!/^[A-Za-z_][A-Za-z_0-9]{0,127}$/.test(name)) throw new Error("変数名には英数字と _ を使い、数字以外で始めてください。");
  if (harness==="Codex" && /^OPENAI_(API_KEY|BASE_URL)$/.test(name) ||
      harness==="Claude" && /^ANTHROPIC_(API_KEY|AUTH_TOKEN|BASE_URL|MODEL|DEFAULT_(OPUS|SONNET|HAIKU)_MODEL)$/.test(name)) return name;
  if (managed.test(name)) throw new Error("起動や接続を管理する変数は変更できません。");
  return name;
}

export function piVariableValue(value: string) {
  if (typeof value !== "string" || !value || value.includes("\0") || new TextEncoder().encode(value).length > 4096) {
    throw new Error("空でない 4 KB 以内の値を入力してください。");
  }
  return value;
}

export function binaryPath(value:string) {
  if (typeof value!=="string" || value && (!value.startsWith("/") || value.length>4096 || /[\p{Cc}\p{Cf}]/u.test(value)))
    throw new Error("実行ファイルの絶対パスを指定してください。");
  return value;
}
