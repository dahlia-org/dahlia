import { expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { colorThemes } from "../src/contract/appearance";

const css = readFileSync(new URL("../src/ui/color-themes.css", import.meta.url), "utf8");
const tokens = [...readFileSync(new URL("../src/ui/style.css", import.meta.url), "utf8").matchAll(/var\(--theme-([\w-]+)\)/g)].map(match => match[1]!);

function palette(theme: string) {
  const block = css.match(new RegExp(`\\[data-color-theme=${theme}\\] \\{([^}]*)\\}`))?.[1] ?? "";
  return Object.fromEntries([...block.matchAll(/--theme-([\w-]+): light-dark\((#\w+|white),(#\w+)\)/g)].map(([, name, light, dark]) => [name!, {light:light!, dark:dark!}]));
}

function luminance(color: string) {
  const hex = color === "white" ? "fff" : color.slice(1);
  const full = hex.length === 3 ? [...hex].map(digit => digit + digit).join("") : hex;
  const [r, g, b] = [0, 2, 4].map(offset => {
    const channel = parseInt(full.slice(offset, offset + 2), 16) / 255;
    return channel <= 0.03928 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r! + 0.7152 * g! + 0.0722 * b!;
}

function contrast(first: string, second: string) {
  const [high, low] = [luminance(first), luminance(second)].sort((a, b) => b - a);
  return (high! + 0.05) / (low! + 0.05);
}

test.each(Object.keys(colorThemes))("the %s theme defines every app color in light and dark with readable text", theme => {
  const colors = palette(theme);
  expect(Object.keys(colors).sort()).toEqual([...new Set(tokens)].sort());
  for (const scheme of ["light", "dark"] as const) {
    for (const [text, surface] of [["foreground", "background"], ["foreground", "muted"], ["muted-foreground", "background"],
      ["muted-foreground", "muted"], ["primary-foreground", "primary"], ["primary", "background"]]) {
      expect(contrast(colors[text!]![scheme], colors[surface!]![scheme]), `${theme} ${scheme} ${text} on ${surface}`).toBeGreaterThanOrEqual(4.5);
    }
  }
});
