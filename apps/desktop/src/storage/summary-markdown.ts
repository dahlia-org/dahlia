import { summaryImageLink } from "../contract/summary-image-link";
import { summaryByteLimit, type SummaryBlock, type SummaryDocument, type SummaryText } from "../contract/summary-document";

function reference(value: SummaryText) {
  return value.transcript_ref ? ` [Transcript ${value.transcript_ref}]` : "";
}

function inline(value: SummaryText) {
  return value.text + reference(value);
}

function tableRow(items: SummaryText[]) {
  const cells = items.map(item => inline(item).replaceAll("|", "\\|").replace(/\r?\n/g, "<br>"));
  return `| ${cells.join(" | ")} |`;
}

function renderBlock(block: SummaryBlock, imageNumber: number, embed: boolean | "content"): string {
  switch (block.type) {
    case "paragraph": return inline(block.content);
    case "heading": return `${"#".repeat(Math.max(3, block.level))} ${inline(block.content)}`;
    case "bulleted_list": return block.items.map(item => `- ${inline(item)}`).join("\n");
    case "numbered_list": return block.items.map((item, index) => `${index + 1}. ${inline(item)}`).join("\n");
    case "checklist": return block.items.map(item => `- [${item.checked ? "x" : " "}] ${inline(item)}`).join("\n");
    case "quote": return inline(block.content).split("\n").map(line => `> ${line}`).join("\n");
    case "code": {
      let width = 3;
      for (const match of block.content.text.matchAll(/`+/g)) width = Math.max(width, match[0].length + 1);
      const fence = "`".repeat(width);
      const language = block.language.replace(/[^A-Za-z0-9_+.-]/g, "");
      const source = reference(block.content).trim();
      return `${fence}${language}\n${block.content.text}\n${fence}${source ? "\n\n" + source : ""}`;
    }
    case "table": return [tableRow(block.headers), tableRow(block.headers.map(() => ({text:"---"}))), ...block.rows.map(tableRow)].join("\n");
    case "image": {
      const label = embed==="content" ? "[]" : `[Screenshot ${imageNumber}]`;
      return (embed ? `!${label}(${summaryImageLink(block.screenshot_id)})\n\n` : label+" ") + inline(block.content);
    }
  }
}

export function summaryMarkdown(document: SummaryDocument, embed: boolean | "content" = false) {
  const parts: string[] = [];
  let imageNumber = 0;
  for (const section of document.sections) {
    if (section.heading) parts.push(`## ${section.heading}`);
    for (const block of section.blocks) {
      if (block.type === "image") imageNumber++;
      parts.push(renderBlock(block, imageNumber, embed));
    }
  }
  if (document.action_items?.length) {
    const lines = document.action_items.map(item => `- [ ] ${item.title}${item.assignee ? ` (${item.assignee})` : ""}`);
    parts.push(["## Action Items", ...lines].join("\n"));
  }
  return parts.join("\n\n");
}

function derivedId(version: string, index: number) {
  const hash = Bun.SHA256.hash(`${version}:${index}`, "hex");
  return `${hash.slice(0,8)}-${hash.slice(8,12)}-4${hash.slice(13,16)}-8${hash.slice(17,20)}-${hash.slice(20,32)}`;
}

function parseText(value: string): SummaryText {
  const marker = / \[Transcript (\d{2,}:[0-5]\d:[0-5]\d)\]$/.exec(value);
  return marker ? {text:value.slice(0, marker.index), transcript_ref:marker[1]} : {text:value};
}

function parseBlock(id: string, value: string): SummaryBlock {
  const heading = /^(#{3,6}) (.+)$/.exec(value);
  if (heading) return {id, type:"heading", level:heading[1]!.length as 3|4|5|6, content:parseText(heading[2]!)};
  const lines = value.split("\n");
  if (lines.every(line => /^- \[[ x]\] /.test(line))) {
    return {id, type:"checklist", items:lines.map(line => ({...parseText(line.slice(6)), checked:line[3] === "x"}))};
  }
  if (lines.every(line => line.startsWith("- "))) return {id, type:"bulleted_list", items:lines.map(line => parseText(line.slice(2)))};
  if (lines.every((line, index) => line.startsWith(`${index + 1}. `))) {
    return {id, type:"numbered_list", items:lines.map(line => parseText(line.slice(line.indexOf(" ") + 1)))};
  }
  if (lines.every(line => line.startsWith("> "))) {
    return {id, type:"quote", content:parseText(lines.map(line => line.slice(2)).join("\n"))};
  }
  if (lines.length > 2 && /^`{3,}[\w+.-]*$/.test(lines[0]!)) {
    const fence = lines[0]!.match(/^`+/)![0];
    if (lines.at(-1) === fence) return {id, type:"code", language:lines[0]!.slice(fence.length), content:{text:lines.slice(1,-1).join("\n")}};
  }
  return {id, type:"paragraph", content:parseText(value)};
}

function* markdownParts(body: string) {
  const lines: string[] = [];
  let fence = "";
  for (const line of body.split("\n")) {
    if (!fence && !line && lines.length) {
      yield lines.join("\n");
      lines.length = 0;
      continue;
    }
    if (!fence) fence = line.match(/^ {0,3}(`{3,}|~{3,})/)?.[1] ?? "";
    else if (line.trim().startsWith(fence) && !line.trim().replaceAll(fence[0]!, "")) fence = "";
    lines.push(line);
  }
  if (lines.length) yield lines.join("\n");
}

export function summaryFromMarkdown(version: string, title: string, body: string): SummaryDocument {
  if (Buffer.byteLength(body) > summaryByteLimit) throw new Error("Summary too large");
  let ordinal = 0;
  const nextId = () => derivedId(version, ordinal++);
  const document: SummaryDocument = {schema_version:3, title, sections:[]};
  for (const part of markdownParts(body)) {
    const section = /^## (.+)$/.exec(part);
    if (section || !document.sections.length) document.sections.push({id:nextId(), heading:section?.[1] ?? "", blocks:[]});
    if (!section) document.sections.at(-1)!.blocks.push(parseBlock(nextId(), part));
    if (document.sections.length > 200 || document.sections.at(-1)!.blocks.length > 500) break;
  }
  if (document.sections.length > 200 || document.sections.at(-1)?.blocks.length === 501 || summaryMarkdown(document) !== body ||
      Buffer.byteLength(JSON.stringify(document)) > summaryByteLimit) {
    document.sections = [{id:derivedId(version, 0), heading:"", blocks:[{id:derivedId(version, 1), type:"paragraph", content:{text:body}}]}];
  }
  return document;
}
