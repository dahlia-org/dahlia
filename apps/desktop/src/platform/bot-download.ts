import { archiveLimit } from "./agent-archive";

type Fetch = (url: string, init: RequestInit) => Promise<Response>;

/** Orca Bots' public share API; a share page link names the share, and its archive comes from a signed storage URL. */
const shareApi = "https://share.onorca.dev";
const storageOrigin = "https://storage.googleapis.com";
const sharePage = /^\/bots\/share\/([A-Za-z0-9_-]{1,128})\/?$/;

class DownloadError extends Error {}
const failed = () => new DownloadError("URL から Bot を取得できませんでした。URL と接続を確認してください。");
const badUrl = () => new DownloadError("https:// で始まる Bot の URL を入力してください。");
const stopped = () => new DownloadError("この共有リンクは停止されたか、存在しません。");

async function bytes(response: Response, limit: number, signal: AbortSignal) {
  if (!response.ok || !response.body || Number(response.headers.get("content-length")) > limit) throw failed();
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    for (;;) {
      const {done, value} = await reader.read();
      signal.throwIfAborted();
      if (done) break;
      size += value.byteLength;
      if (size > limit) throw failed();
      chunks.push(value);
    }
  } finally { await reader.cancel().catch(() => {}); }
  return Buffer.concat(chunks);
}

async function json(response: Response, signal: AbortSignal) {
  try { return JSON.parse((await bytes(response, 1_048_576, signal)).toString("utf8")); }
  catch (error) { throw error instanceof DownloadError ? error : failed(); }
}

/** Follows at most five redirects, each over HTTPS, so a link never downgrades. */
async function request(fetcher: Fetch, url: string, init: RequestInit) {
  for (let hop = 0; hop <= 5; hop++) {
    const target = new URL(url);
    if (target.protocol !== "https:" || target.username || target.password) throw badUrl();
    if (/\/agent\.json$/i.test(decodeURIComponent(target.pathname))) throw failed();
    const response = await fetcher(url, {...init, redirect:"manual"});
    const location = response.headers.get("location");
    if (response.status < 300 || response.status > 399 || !location) return response;
    await response.body?.cancel();
    url = new URL(location, url).href;
  }
  throw failed();
}

async function shared(fetcher: Fetch, id: string, signal: AbortSignal) {
  const resolved = await request(fetcher, `${shareApi}/v1/bot-shares/${id}`, {signal});
  if (resolved.status === 404) throw stopped();
  const {share} = await json(resolved, signal) ?? {};
  const {versionId, archiveSha256, compressedBytes} = share?.version ?? {};
  if (typeof versionId !== "string" || !/^[A-Za-z0-9_-]{1,128}$/.test(versionId) || typeof archiveSha256 !== "string" ||
      !/^[a-f0-9]{64}$/.test(archiveSha256) || !Number.isSafeInteger(compressedBytes) || compressedBytes < 1 || compressedBytes > archiveLimit) throw failed();
  const {grant} = await json(await request(fetcher, `${shareApi}/v1/bot-shares/${id}/download-grants`, {
    method:"POST", headers:{"content-type":"application/json"}, body:JSON.stringify({versionId}), signal,
  }), signal) ?? {};
  if (typeof grant?.url !== "string" || new URL(grant.url).origin !== storageOrigin) throw failed();
  const data = await bytes(await fetcher(grant.url, {redirect:"error", signal}), compressedBytes, signal);
  if (data.length !== compressedBytes || new Bun.CryptoHasher("sha256").update(data).digest("hex") !== archiveSha256) throw failed();
  return data;
}

/** The bytes a bot URL serves: an Orca share link's verified archive, or a direct `.tar.gz` or JSON over HTTPS. */
export async function downloadBot(input: string, fetcher: Fetch = fetch, cancel?:AbortSignal): Promise<Uint8Array> {
  let url: URL;
  try { url = new URL(input.trim()); } catch { throw badUrl(); }
  if (url.protocol !== "https:" || url.username || url.password) throw badUrl();
  const timeout = AbortSignal.timeout(60_000);
  const signal = cancel ? AbortSignal.any([cancel, timeout]) : timeout;
  const id = url.hostname === "share.orca.dev" || url.hostname === "share.onorca.dev" ? sharePage.exec(url.pathname)?.[1] : undefined;
  try {
    return id ? await shared(fetcher, id, signal) : await bytes(await request(fetcher, url.href, {signal}), archiveLimit, signal);
  } catch (error) { throw error instanceof DownloadError ? error : failed(); }
}
