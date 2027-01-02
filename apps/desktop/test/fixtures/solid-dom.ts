import { afterEach, beforeAll, expect } from "bun:test";
import { Window } from "happy-dom";
import { build } from "vite";
import { solidViews } from "../../vite.config";
import type * as Fixture from "./windows";

export const reactModule=/(?:^|\/)node_modules\/(?:react|react-dom|react-markdown|lucide-react|radix-ui|@radix-ui\/react-[^/]+)\//;

// Bun's test loader would compile TSX as React. Exercise the browser transform instead.
export let fixture:(window:Window,storage?:Window["localStorage"])=>typeof Fixture;
let buildPromise:Promise<void>|undefined;
export const buildFixture=()=>buildPromise ??= compile();

async function compile() {
  const result = await build({
    configFile:false, logLevel:"error", plugins:[solidViews()],
    build:{write:false,lib:{entry:import.meta.dir+"/windows.tsx",name:"fixture",formats:["iife"]}},
  });
  const bundle = Array.isArray(result) ? result[0] : result;
  if (!bundle || !("output" in bundle)) throw new Error("Missing test bundle");
  const chunk = bundle.output[0];
  expect(Object.keys(chunk.modules).filter(id=>reactModule.test(id))).toEqual([]);
  const load = new Function("globalThis","MutationObserver","getComputedStyle","requestAnimationFrame","cancelAnimationFrame",
    "window","document","Node","Element","HTMLElement","localStorage","ResizeObserver","innerHeight","innerWidth","FormData","navigator",
    chunk.code+"\nreturn fixture");
  fixture = (window,storage=window.localStorage) => load(window,window.MutationObserver,window.getComputedStyle.bind(window),window.requestAnimationFrame.bind(window),window.cancelAnimationFrame.bind(window),
    window,window.document,window.Node,window.Element,window.HTMLElement,storage,window.ResizeObserver,window.innerHeight,window.innerWidth,window.FormData,window.navigator);
}

export function solidDOM() {
  beforeAll(buildFixture,15000);
  const cleanup:Array<()=>void>=[];
  afterEach(()=>{for (const close of cleanup.splice(0)) close();});
  return function mount(render:(app:typeof Fixture)=>()=>void,language:"ja"|"en"="ja") {
    const window=new Window();
    const app=fixture(window);
    app.setLanguage(language);
    const dispose=render(app);
    cleanup.push(()=>{dispose();window.close();});
    app.flush();
    return window.document.body;
  };
}
