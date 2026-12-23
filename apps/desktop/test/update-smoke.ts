import { $ } from "bun";
import {generateKeyPairSync, sign} from "node:crypto";
import {mkdtemp, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {bundleUpdates} from "../bundle-updates";

const [source] = new Bun.Glob("build/dev-macos-*/*.app").scanSync({onlyFiles:false});
if (!source) throw new Error("Run bun run build first");
const home = await mkdtemp(join(tmpdir(),"dahlia-updates-"));
const contents = join(home,"Dahlia Updates Smoke.app/Contents");
const {publicKey,privateKey} = generateKeyPairSync("ed25519");
const key = publicKey.export({type:"spki", format:"der"}).subarray(-32).toString("base64");
const signed = (text: string) => sign(null,Buffer.from(text),privateKey).toString("base64");
let requests = 0;
const server = Bun.serve({hostname:"127.0.0.1",port:0,fetch(request) {
  if (new URL(request.url).pathname !== "/appcast.xml") return new Response(null,{status:404});
  requests++;
  const feed = `<?xml version="1.0"?><rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
  <title>Dahlia test</title><item><title>Test</title><sparkle:version>999.0</sparkle:version>
  <enclosure url="${new URL("fixture.zip",request.url)}" type="application/octet-stream" length="7" sparkle:edSignature="${signed("fixture")}"/></item></channel></rss>\n`;
  return new Response(`${feed}<!-- sparkle-signatures:\nedSignature: ${signed(feed)}\nlength: ${Buffer.byteLength(feed)}\n-->\n`,
    {headers:{"Content-Type":"application/xml"}});
}});
try {
  await $`ditto ${source}/Contents ${contents}`;
  process.env.ELECTROBUN_BUILD_ENV = "canary";
  process.env.DAHLIA_DESKTOP_PUBLIC_KEY = key;
  process.env.DAHLIA_DESKTOP_APPCAST = "https://example.invalid/appcast.xml";
  await bundleUpdates(contents);
  const plist = join(contents,"Info.plist");
  await $`plutil -replace CFBundleIdentifier -string ${"local.dahlia.smoke."+crypto.randomUUID()} ${plist}`;
  await $`plutil -replace SUFeedURL -string ${server.url+"appcast.xml"} ${plist}`;
  const version = Bun.file(join(contents,"Resources/version.json"));
  await Bun.write(version,JSON.stringify({...await version.json(),channel:"canary"}));
  const main = Bun.file(join(contents,"Resources/app/bun/index.js"));
  await Bun.write(main, await main.text()+`
    setTimeout(() => exports_Utils.quit(), 15000);
    const searchBeforeProbe = store.library.searchInteractive.bind(store.library);
    store.library.searchInteractive = async filter => {
      if (filter.query === "update-smoke" && updates.status === "available") {
        await Bun.write(${JSON.stringify(join(home,"available"))}, "available");
        exports_Utils.quit();
      }
      return searchBeforeProbe(filter);
    };`);
  const html = Bun.file(join(contents,"Resources/app/views/main/index.html"));
  await Bun.write(html,(await html.text()).replace("</body>",`<script>const probe = setInterval(() => {
    const input = document.querySelector('#search');
    if (!input || !document.querySelector('.app-update')) return;
    clearInterval(probe);
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(input,'update-smoke');
    input.dispatchEvent(new Event('input',{bubbles:true}));
  }, 100)</script></body>`));
  const cwd = join(contents,"MacOS");
  const launcher = Bun.spawn([join(cwd,"launcher")],{cwd, env:{...process.env, HOME:home},stdout:"inherit",stderr:"inherit"});
  if (await launcher.exited !== 0 || requests !== 1 || !await Bun.file(join(home,"available")).exists()) {
    throw new Error(`Missing signed update notification (${requests} probes)`);
  }
  console.log("PASS: Electrobun → Sparkle → local signed feed → update available");
} finally {
  server.stop(true);
  await rm(home,{recursive:true,force:true});
}
