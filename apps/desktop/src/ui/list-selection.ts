export type Selection = {ids: string[]; anchor?: string};
type Modifiers = {metaKey: boolean; shiftKey: boolean};

export function selectItem(page: string[], selection: Selection | undefined, current: string | undefined,
  id: string, {metaKey, shiftKey}: Modifiers): Selection | undefined {
  if (!selection && !metaKey && !shiftKey) return;
  const anchor = selection ? selection.anchor : current;
  const previous = selection?.ids ?? (current && current !== id ? [current] : []);
  const selected = new Set(previous);
  if (shiftKey && anchor && page.includes(anchor)) {
    const start = page.indexOf(anchor);
    const end = page.indexOf(id);
    if (!metaKey) selected.clear();
    for (const key of page.slice(Math.min(start,end), Math.max(start,end) + 1)) selected.add(key);
    return {ids:page.filter(key => selected.has(key)), anchor};
  }
  if (selected.has(id)) selected.delete(id);
  else selected.add(id);
  return {ids:page.filter(key => selected.has(key)), anchor:id};
}
