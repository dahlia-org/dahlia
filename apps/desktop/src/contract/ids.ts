declare const kind: unique symbol;
type Kind = "meeting" | "recording" | "thread";
type Id<K extends Kind> = string & {readonly [kind]: K};
export type MeetingId = Id<"meeting">;
export type RecordingId = Id<"recording">;
export type ThreadId = Id<"thread">;

export type InputId<K extends Kind> = string & {readonly [kind]?: K};

export function storageId<K extends Kind>(kind: K, value: InputId<NoInfer<K>>): Id<K> {
  if (typeof value !== "string" || !value) throw new Error("識別子を確認してください。");
  return value as Id<K>;
}
