export type MeetingLabels = {description:string; tags:string[]};
export type SavedLabels = MeetingLabels & {revision:string};
export type LabelEdit = MeetingLabels & {expected:string | null};

export function tagKey(tag: string) {
  return tag.trim().normalize("NFKC").toLowerCase();
}

export function checkedLabels(description: string, tags: string[]): MeetingLabels {
  if (typeof description !== "string" || description.length > 240 || /[\0\r\n]/.test(description) || !Array.isArray(tags)) {
    throw new Error("会議情報を確認してください。");
  }
  const unique = new Map<string, string>();
  for (const tag of tags) {
    if (typeof tag !== "string" || !tag.trim() || tag.length > 120 || /[\0\r\n]/.test(tag)) throw new Error("会議情報を確認してください。");
    const key = tagKey(tag);
    if (!unique.has(key)) unique.set(key, tag.trim());
    if (unique.size > 100) throw new Error("タグは100件までです。");
  }
  return {description:description.trim(), tags:[...unique.values()]};
}
