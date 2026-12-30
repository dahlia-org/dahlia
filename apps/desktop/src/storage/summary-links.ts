import { fromMarkdown, type Handle } from "mdast-util-from-markdown";
import { gfmFromMarkdown } from "mdast-util-gfm";
import { gfm } from "micromark-extension-gfm";
import { defaultUrlTransform } from "react-markdown";
import type { SummaryDocument } from "../contract/summary-document";
import { summaryMarkdown } from "./summary-markdown";
import type { Shot } from "../contract/media";
import { summaryImageId } from "../contract/summary-image-link";

type Node=ReturnType<typeof fromMarkdown>["children"][number];
type Range={from:number;to:number};
type Edit=Range & {text:string};
export type ImageResolver=(id:string)=>string|null|undefined;

// Undefined means the Summary stands on its own. Otherwise at least one of these images must be visible.
export function summaryOnlyImages(body:string,structure?:SummaryDocument) {
  // Generated screenshot numbers are not authored descriptions.
  if (structure) body=summaryMarkdown(structure,"content");
  const ids=new Set<string>();
  if (!body.trim()) return ids;
  const {tree,definitions,footnotes}=parseSummary(body);
  const referenced=new Set<string>();
  function content(node:Node):boolean {
    if (node.type==="definition" || node.type==="footnoteDefinition" || node.type==="html") return false;
    if (node.type==="footnoteReference") referenced.add(node.identifier);
    if (node.type==="image" || node.type==="imageReference") {
      if (node.alt?.trim()) return true;
      const source=node.type==="image" ? node : definitions.get(node.identifier);
      const id=source && summaryImageId(source.url);
      if (id) ids.add(id);
      else if (source && !node.alt && defaultUrlTransform(source.url)) return true;
      return false;
    }
    if (node.type==="table") {
      const width=node.children[0]?.children.length ?? 0;
      return node.children.some(row=>row.children.slice(0,width).some(content));
    }
    if ("children" in node) return node.children.some(content);
    return "value" in node && !!node.value.trim();
  }
  if (tree.children.some(content)) return;
  // Iterating the growing set follows nested notes without revisiting cycles.
  for (const key of referenced) if (footnotes.get(key)?.children.some(content)) return;
  return ids;
}

export function hasSummaryContent(body:string,shots:()=>Shot[],structure?:SummaryDocument) {
  return summaryImagesVisible(summaryOnlyImages(body,structure),shots);
}

export function summaryImagesVisible(ids:ReadonlySet<string>|undefined,shots:()=>Shot[]) {
  return !ids || ids.size>0 && shots().some(shot=>!shot.hidden && ids.has(shot.id));
}

function markdownAlt(alt:string,body:string,{from,to}:Range) {
  if (!alt.trim()) return "&#160;";
  // Markdown images start and end with punctuation. Keep the same flanking
  // around emphasis, and break numeric labels before they can become lists.
  const left=/[*_~]/.test(body[from-1] ?? "") || /^[0-9]+$/.test(alt);
  const right=/[*_~]/.test(body[to] ?? "");
  const text=alt.replace(/^.|.$|[\r\n!-/:-@[-\x60{-~]/gsu,(char,index:number)=>{
    if ((index===0 && left) || (index+char.length===alt.length && right) || /\s/u.test(char)) {
      return "&#"+char.codePointAt(0)+";";
    }
    return /[!-/:-@[-\x60{-~]/.test(char) ? "\\"+char : char;
  });
  return text;
}

// mdast decodes entities and escapes. Capture the destination token before decoding
// so rewriting a shared, multiline definition never touches its label or title.
function parseSummary(body:string) {
  const destinations=new Map<object,NonNullable<Node["position"]>>();
  const capture:Handle=function(token) {
    destinations.set(this.stack.at(-1)!,token);
  };
  const definitions=new Map<string,Extract<Node,{type:"definition"}>>();
  const footnotes=new Map<string,Extract<Node,{type:"footnoteDefinition"}>>();
  const images:Extract<Node,{type:"image"|"imageReference"}>[]=[];
  const shared=new Set<string>();
  function visit(node:Node) {
    if (node.type==="definition" && !definitions.has(node.identifier)) definitions.set(node.identifier,node);
    if (node.type==="footnoteDefinition" && !footnotes.has(node.identifier)) footnotes.set(node.identifier,node);
    if (node.type==="image" || node.type==="imageReference") images.push(node);
    if (node.type==="linkReference") shared.add(node.identifier);
    if ("children" in node) node.children.forEach(visit);
  }
  // The GFM autolink postprocessor splits decoded text into unpositioned nodes.
  // Keep syntax extensions, but edit only the original positioned tree.
  const syntax=gfmFromMarkdown().map(extension=>({...extension,transforms:[]}));
  const tree=fromMarkdown(body,{extensions:[gfm()],mdastExtensions:[syntax,{
    enter:{resourceDestination:capture,definitionDestination:capture},
  }]});
  tree.children.forEach(visit);
  return {tree,definitions,footnotes,images,shared,destinations};
}

export function imageEdits(body:string,resolve:ImageResolver,format:"markdown"|"text"="markdown") {
  if (!body.includes("![")) return [];
  const {tree,definitions,images,shared,destinations}=parseSummary(body);
  // micromark consumes a leading BOM before measuring every node and token.
  const origin=body.length-tree.position!.end.offset!;
  function range(position:NonNullable<Node["position"]>):Range {
    return {from:origin+position.start.offset!,to:origin+position.end.offset!};
  }
  const edits=new Map<Node,Edit>();
  const detached=new Set<Node>();
  const expected:string[]=[];
  const destinationsOnly=new Map<Node,Edit>();
  for (const image of images) {
    const source=image.type==="image" ? image : definitions.get(image.identifier);
    if (!source) continue;
    const id=summaryImageId(source.url);
    const url=id ? resolve(id) : null;
    if (url!==undefined) expected.push(url===null ? source.url : url==="<>" ? "" : url);
    if (url===null) continue;
    const destination=range(destinations.get(source)!);
    destinationsOnly.set(source,{...destination,text:url ?? "<>"});
    if (url!==undefined) {
      edits.set(source,{...destination,text:url});
      continue;
    }
    detached.add(image);
    const span=range(image.position!);
    const alt=image.alt ?? "";
    const text=format==="text" ? alt : markdownAlt(alt,body,span);
    edits.set(image,{...span,text});
    // Removing a definition changes how the next indented line is parsed.
    if (source.type==="definition") edits.set(source,format==="markdown" || shared.has(source.identifier)
      ? {...destination,text:"<>"} : {...range(source.position!),text:""});
  }
  const result=[...edits.values()];
  if (detached.size && format==="markdown") {
    // Keep literal openers literal. After substitution they can start a definition,
    // HTML block or entity that hides the rest of the paragraph from a second parse.
    function protect(node:Node) {
      if (!("children" in node)) return;
      let nextImage:number|undefined;
      for (let i=node.children.length-1;i>=0;i--) {
        const child=node.children[i]!;
        if (detached.has(child)) nextImage=range(child.position!).from;
        else if (child.type==="text" && nextImage!==undefined) {
          const {from,to}=range(child.position!);
          const raw=body.slice(from,to);
          const closed=raw.includes("\\]") ? -1 : raw.lastIndexOf("]");
          const tagged=raw.lastIndexOf(">");
          for (const match of raw.matchAll(/\\[\\[<&]|[<[&]/g)) {
            const opener=match[0];
            if (opener.startsWith("\\")) continue;
            if (opener==="[" && match.index<closed) continue;
            if (opener==="<" && (match.index<tagged || /\s/.test(raw[match.index+1] ?? ""))) continue;
            if (opener==="&" && (to!==nextImage || !/^&(?:#[xX]?)?[a-zA-Z0-9]*$/.test(raw.slice(match.index)))) continue;
            const start=from+match.index;
            result.push({from:start,to:start+1,text:"\\"+opener});
          }
        } else protect(child);
      }
    }
    tree.children.forEach(protect);
  }
  result.sort((a,b)=>a.from-b.from);
  if (!detached.size || format==="text") return result;

  // GFM can join several replacements into one autolink, swallowing later images.
  // Compare resolved destinations in source order, including repeated references.
  function preservesImages() {
    const parsed=parseSummary(applyEdits(body,result));
    return parsed.images.length===expected.length && parsed.images.every((image,i)=>{
      const source=image.type==="image" ? image : parsed.definitions.get(image.identifier);
      return source?.url===expected[i];
    });
  }
  if (preservesImages()) return result;
  for (const image of detached) {
    const edit=edits.get(image)!;
    // A line-leading comment would turn the whole paragraph into an HTML block.
    if (/\S/.test(body[edit.from-1] ?? "")) edit.text="<!---->"+edit.text;
    if (/\S/.test(body[edit.to] ?? "")) edit.text+="<!---->";
  }
  if (preservesImages()) return result;
  // Keep the original syntax boundaries and clear only unavailable destinations.
  return [...destinationsOnly.values()].sort((a,b)=>a.from-b.from);
}

export function rewriteSummaryLinks(body:string,resolve:ImageResolver,format:"markdown"|"text"="markdown") {
  return applyEdits(body,imageEdits(body,resolve,format));
}

function applyEdits(body:string,edits:Edit[]) {
  let start=0,result="";
  for (const {from,to,text} of edits) {
    result+=body.slice(start,from)+text;
    start=to;
  }
  return result+body.slice(start);
}
