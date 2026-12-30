import { memo, useEffect, useRef, useState, type ReactNode } from "react";
import Markdown, { defaultUrlTransform } from "react-markdown";
import remarkGfm from "remark-gfm";

const plugins = [remarkGfm];

type Props = {
  content: string;
  localImage?: (url:string, alt:string) => ReactNode;
  localLink?: (href: string) => (() => void) | undefined;
  renderCodeBlock?: (block: { code: string; language?: string; children: ReactNode }) => ReactNode;
};

export const ChatMarkdown = memo(function ChatMarkdown({ content, localLink, localImage, renderCodeBlock }: Props) {
  return <div className="chat-markdown"><Markdown remarkPlugins={plugins} skipHtml
    urlTransform={(url, key) => (key === "href" && localLink?.(url)) || (key === "src" && localImage) ? url : defaultUrlTransform(url)} components={{
    a: ({ href, title, children }) => {
      const open = href && localLink?.(href);
      return <a href={href} title={title} onClick={open ? event => { event.preventDefault(); open(); } : undefined}>{children}</a>;
    },
    pre: ({ node, children }) => {
      const pre = <pre>{children}</pre>;
      const element = node?.children[0];
      if (!renderCodeBlock || element?.type !== "element" || element.tagName !== "code") return pre;
      const text = element.children[0];
      if (text?.type !== "text" || !text.value.trim()) return pre;
      const classes = element.properties.className;
      const language = Array.isArray(classes) ? classes.map(String).find(name => name.startsWith("language-"))?.slice(9) : undefined;
      return renderCodeBlock({ code: text.value.replace(/\n$/, ""), language, children: pre });
    },
    table: ({ children }) => <div className="chat-markdown-table"><table>{children}</table></div>,
    // Display image references without automatically fetching model-supplied URLs.
    img: ({ src, alt }) => {
      const url=String(src ?? "");
      const href=defaultUrlTransform(url);
      return localImage?.(url,alt ?? "") ?? <a href={href}>{alt || href}</a>;
    },
    input: ({ checked }) => <input data-slot="markdown-checkbox" type="checkbox" checked={checked} disabled />,
  }}>{content}</Markdown></div>;
});

// Keep the complete stream in AiChat; coalesce only the expensive Markdown projection.
export function StreamingChatMarkdown({ content }: { content: string }) {
  const [visible, setVisible] = useState(content);
  const latest = useRef(content);
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined);
  useEffect(() => {
    latest.current = content;
    if (timer.current !== undefined) return;
    timer.current = setTimeout(() => {
      timer.current = undefined;
      setVisible(latest.current);
    }, 100);
  }, [content]);
  useEffect(() => () => { clearTimeout(timer.current); timer.current = undefined; }, []);
  return <ChatMarkdown content={visible} />;
}
