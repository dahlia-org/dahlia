export function Highlight({text, match}: {text: string; match?: string}) {
  const start = match ? text.indexOf(match) : -1;
  if (!match || start < 0) return text;
  return <>{text.slice(0, start)}<mark>{match}</mark>{text.slice(start + match.length)}</>;
}
