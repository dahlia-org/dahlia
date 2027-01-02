export const reminderDisclosure = "指定した日時に一度だけ、Bot のホームチャットで実行します。アプリの終了中や自動実行の停止中は再開まで待ちます。";
export const reminderLimit = 500;

export function localTime(at:number) {
  const instant = new Date(at);
  return new Date(at-instant.getTimezoneOffset()*60000).toISOString().slice(0,16);
}
