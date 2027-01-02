export const storageParts = [
  ["recordings","録音"],["database","データベース（画像を含む）"],
  ["backups","バックアップ"],["ai","AI 関連"],["other","その他"],
] as const;

export function formatBytes(bytes:number, locale:string) {
  const index = bytes>=1e9 ? 3 : bytes>=1e6 ? 2 : bytes>=1e3 ? 1 : 0;
  const unit = ["byte","kilobyte","megabyte","gigabyte"][index];
  return new Intl.NumberFormat(locale,{style:"unit",unit,maximumFractionDigits:1}).format(bytes/1000**index);
}
