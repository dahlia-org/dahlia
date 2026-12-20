// Markdown for the macOS chat surface. Raw HTML in the text is shown as text, never parsed, so a model's reply cannot
// add scripts or elements to the page; markdown-it also rejects javascript:, vbscript:, file: and data: links.
import MarkdownIt from "markdown-it";

const markdown = new MarkdownIt({ html: false, linkify: true, breaks: true });

markdown.renderer.rules.fence = (tokens, index) => {
  const token = tokens[index]!;
  const language = token.info.trim().split(/\s+/)[0] ?? "";
  const head = `<div class="code-head"><span>${markdown.utils.escapeHtml(language)}</span>`
    + `<button type="button" class="icon-button" data-action="copy-code" data-icon="copy"></button></div>`;
  return `<div class="code">${head}<pre><code>${markdown.utils.escapeHtml(token.content.replace(/\n$/, ""))}</code></pre></div>\n`;
};
markdown.renderer.rules.code_block = markdown.renderer.rules.fence;
// A wide table scrolls by itself instead of widening the conversation.
markdown.renderer.rules.table_open = () => `<div class="table"><table>\n`;
markdown.renderer.rules.table_close = () => `</table></div>\n`;

/**
 * The text's top-level blocks (paragraphs, lists, tables, code), each as HTML. While a reply streams in, only its last
 * blocks change, so the page compares these strings and replaces just the blocks that differ.
 */
export function markdownBlocks(source: string, linkBaseURL?: string): string[] {
  const env = {};
  const tokens = markdown.parse(source, env);
  if (linkBaseURL) {
    for (const token of tokens) {
      for (const child of token.children ?? []) {
        const href = child.type === "link_open" ? child.attrGet("href") : null;
        if (typeof href === "string" && href) {
          try { child.attrSet("href", new URL(href, linkBaseURL).href); } catch { /* Leave malformed links inert in the native router. */ }
        }
      }
    }
  }
  const blocks: string[] = [];
  let start = 0;
  let depth = 0;
  for (const [index, token] of tokens.entries()) {
    depth += token.nesting;
    if (depth === 0) {
      blocks.push(markdown.renderer.render(tokens.slice(start, index + 1), markdown.options, env));
      start = index + 1;
    }
  }
  return blocks;
}
