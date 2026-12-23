export const projectIcons = [
  "folder", "work", "workspace", "analytics", "finance", "balance", "award", "tag", "notes", "writing",
  "book", "education", "code", "terminal", "tools", "ideas", "science", "medical", "fitness", "wellness",
  "music", "entertainment", "art", "painting", "spark", "travel", "global", "globalWorkspace", "animals", "plant",
] as const;
export const projectColors = ["neutral", "red", "orange", "yellow", "green", "blue", "purple", "pink"] as const;
export type ProjectIcon = typeof projectIcons[number];
export type ProjectColor = typeof projectColors[number];
export type ProjectAppearance = {icon: ProjectIcon; color: ProjectColor};
export const defaultProjectAppearance: ProjectAppearance = {icon: "folder", color: "neutral"};

export function checkedAppearance(value: unknown): ProjectAppearance {
  const {icon, color} = (value ?? {}) as Partial<ProjectAppearance>;
  if (!icon || !color || !projectIcons.includes(icon) || !projectColors.includes(color)) {
    throw new Error("プロジェクトのアイコンと色を確認してください。");
  }
  return {icon, color};
}
