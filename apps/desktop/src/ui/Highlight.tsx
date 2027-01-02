export function highlight(text:string,match?:string) {
  const index=match ? text.indexOf(match) : -1;
  if (!match || index<0) return text;
  return <>{text.slice(0,index)}<mark>{match}</mark>{text.slice(index+match.length)}</>;
}
