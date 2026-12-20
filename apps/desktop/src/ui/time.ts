export const phases = { starting: "録音準備中", recording: "録音中", stopping: "保存中", transcribing: "文字起こし中" };
export const date = (ms: number) => new Date(ms).toLocaleString("ja-JP", { dateStyle: "medium", timeStyle: "short" });
export const clock = (ms: number) => new Date(ms).toLocaleTimeString("ja-JP", {timeStyle:"short"});

export function elapsed(ms: number) {
  const seconds = Math.max(0, Math.floor(ms / 1000));
  const parts = [Math.floor(seconds / 60) % 60, seconds % 60];
  if (seconds >= 3600) parts.unshift(Math.floor(seconds / 3600));
  return parts.map(n => String(n).padStart(2, "0")).join(":");
}

export function group(ms: number, today: Date) {
  const day = new Date(ms);
  const midnight = new Date(today.getFullYear(), today.getMonth(), today.getDate());
  if (day >= midnight) return "今日";
  midnight.setDate(midnight.getDate() - 1);
  if (day >= midnight) return "昨日";
  midnight.setDate(midnight.getDate() - 5);
  if (day >= midnight) return "過去7日間";
  return day.toLocaleDateString("ja-JP", {year:"numeric",month:"long"});
}
