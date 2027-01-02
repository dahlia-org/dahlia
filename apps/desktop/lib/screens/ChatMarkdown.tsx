import { createMemo, onCleanup } from "solid-js";
import { micromark } from "micromark";
import { gfm, gfmHtml } from "micromark-extension-gfm";
import { render, type JSX } from "@solidjs/web";

type Props = {
  content:string;
  localLink?:(href:string)=>(()=>void)|undefined;
  localImage?:(url:string,alt:string)=>Node|undefined;
  renderCodeBlock?:(block:{code:string;language?:string;children:HTMLPreElement})=>JSX.Element;
};

function markdown({content,localLink,localImage,renderCodeBlock}:Props) {
  const template = document.createElement("template");
  // Preserve app URLs only in inert markup. Validate every destination before connecting it.
  template.innerHTML = micromark(content,{
    allowDangerousProtocol:!!(localLink || localImage),
    extensions:[gfm()],
    htmlExtensions:[gfmHtml(),{exit:{htmlFlowData(){},htmlTextData(){}}}],
  });
  const fragment = template.content;
  for (const image of fragment.querySelectorAll("img")) {
    const href = image.getAttribute("src") ?? "";
    const local = localImage?.(href,image.alt);
    if (local) {image.replaceWith(local);continue;}
    const link = document.createElement("a");
    link.setAttribute("href",href);
    link.textContent = image.alt || href;
    image.replaceWith(link);
  }
  for (const link of fragment.querySelectorAll("a[href]")) {
    const href = link.getAttribute("href")!;
    // Resolve GFM footnotes before mounting: other messages can use the same IDs.
    if (link.hasAttribute("data-footnote-ref") || link.hasAttribute("data-footnote-backref")) {
      const target = fragment.getElementById(href.slice(1));
      if (target) {
        if (target.tagName==="LI") target.tabIndex = -1;
        link.addEventListener("click",event=>{
          event.preventDefault();
          event.stopPropagation();
          target.focus();
        });
        continue;
      }
    }
    const open = localLink?.(href);
    if (open) link.addEventListener("click",event=>{event.preventDefault();open();});
    else if (!["https:","http:","mailto:","irc:","ircs:","xmpp:"].includes(URL.parse(href,"https://local.invalid/")?.protocol ?? "")) {
      link.removeAttribute("href");
    }
  }
  for (const table of fragment.querySelectorAll("table")) {
    const wrapper = document.createElement("div");
    wrapper.className = "chat-markdown-table";
    table.replaceWith(wrapper);
    wrapper.append(table);
  }
  for (const box of fragment.querySelectorAll("input")) {
    box.dataset.slot = "markdown-checkbox";
    box.disabled = true;
  }
  if (renderCodeBlock) for (const pre of fragment.querySelectorAll("pre")) {
    const child = pre.querySelector("code");
    if (!child) continue;
    const code = child.textContent.replace(/\n$/,"");
    const language = child.className.match(/^language-(\S+)/)?.[1];
    const mount = document.createElement("div");
    pre.replaceWith(mount);
    onCleanup(render(()=>renderCodeBlock({code,language,children:pre}),mount));
  }
  return Array.from(fragment.childNodes);
}

export function ChatMarkdown(props:Props) {
  const nodes = createMemo(()=>markdown(props));
  return <div class="chat-markdown">{nodes()}</div>;
}
