export const widthKey="screenshot-grid-width";
export function thumbnailWidth() {
  try {
    const width=Number(localStorage.getItem(widthKey));
    if (width>=110 && width<=200) return width;
  } catch {}
  return 200;
}
