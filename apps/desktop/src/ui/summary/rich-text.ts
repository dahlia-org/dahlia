export function richText(preview:HTMLElement, slack:boolean) {
  const content=preview.cloneNode(true) as HTMLElement;
  for (const image of content.querySelectorAll(".summary-image")) image.replaceWith(image.getAttribute("aria-label") ?? "");
  for (const box of content.querySelectorAll("input")) box.replaceWith(box.checked ? "☑ " : "☐ ");
  for (const link of content.querySelectorAll("a")) {
    if (!/^https?:\/\//i.test(link.getAttribute("href") ?? "")) link.replaceWith(...link.childNodes);
  }
  if (slack) {
    for (const heading of content.querySelectorAll("h1,h2,h3,h4,h5,h6")) {
      const strong=document.createElement("strong");
      strong.append(...heading.childNodes);
      heading.replaceWith(strong,document.createElement("br"));
    }
    for (const table of content.querySelectorAll("table")) {
      const lines=Array.from(table.rows,row=>Array.from(row.cells,cell=>cell.textContent).join(" | "));
      const block=document.createElement("pre");
      block.textContent=lines.join("\n");
      table.replaceWith(block);
    }
  }
  return `<meta charset="utf-8">${content.innerHTML}`;
}
