/** The fonts kumu measures and draws with; the app serves them from its bundle, so kumu never fetches Google Fonts. */
const FONTS = [["Noto Sans JP", 400, "NotoSansJP-400"], ["Noto Sans JP", 700, "NotoSansJP-700"], ["Cascadia Mono", 400, "CascadiaMono-400"], ["Cascadia Mono", 700, "CascadiaMono-700"]] as const;

export async function loadAssets() {
  for (const [family, weight, file] of FONTS) document.fonts.add(new FontFace(family, `url(dahlia-canvas://file/${file}.woff2)`, { weight: String(weight) }));
  const response = await fetch("dahlia-canvas://file/canvas-icons.json");
  const icons = await response.json() as Record<string, string>;
  return {
    webFonts: false,
    resolveIcon(name: string, color: string) {
      const key = name.startsWith("tabler:") ? name.slice(7) : "";
      if (!Object.hasOwn(icons, key)) return null;
      const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24">${icons[key]!.replaceAll("currentColor", `#${color}`)}</svg>`;
      return `data:image/svg+xml,${encodeURIComponent(svg)}`;
    },
  };
}
