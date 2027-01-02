export function moveCategory(event:KeyboardEvent,navigation:HTMLElement,search:HTMLInputElement|null) {
  if (event.isComposing || event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return;
  const rows = [...navigation.querySelectorAll<HTMLButtonElement>("button:not(:disabled)")];
  const index = rows.indexOf(event.target as HTMLButtonElement);
  if (index < 0) return;
  const horizontal = navigation.scrollWidth > navigation.clientWidth;
  let target: HTMLElement | undefined | null;
  if (event.key === "Home") target = rows[0];
  else if (event.key === "End") target = rows.at(-1);
  else if (event.key === "ArrowUp" || horizontal && event.key === "ArrowLeft") target = index ? rows[index - 1] : search;
  else if (event.key === "ArrowDown" || horizontal && event.key === "ArrowRight") target = rows[index + 1];
  else return;
  event.preventDefault();
  target?.focus();
}
