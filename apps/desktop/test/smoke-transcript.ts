export function checkTranscriptReading(panel:HTMLElement) {
  const fixture=document.createElement("div");
  fixture.className="tabs";
  fixture.style.cssText="position:fixed;inset:0 auto auto 0;height:320px;opacity:0;pointer-events:none";
  const copy=panel.cloneNode(true) as HTMLElement;
  const actions=copy.querySelector<HTMLElement>(".transcript-actions")!;
  const original=actions.innerHTML;
  const row=copy.querySelector<HTMLElement>(".line")!;
  row.querySelector("p")!.textContent="折り返された発話をスクロールしても文章全体が読める必要があります。".repeat(30);
  copy.replaceChildren(actions,row,row.cloneNode(true),row.cloneNode(true));
  fixture.append(copy);
  document.body.append(fixture);
  try {
    for (const width of [320,720,1200]) {
      fixture.style.width=`${width}px`;
      for (const expanded of [false,true]) {
        actions.innerHTML=original;
        if (!expanded) actions.replaceChildren(actions.querySelector("button[aria-haspopup=dialog]")!);
        else for (const label of ["2026/12/25 12:34:56","第2版（現在）2026/12/25 12:34:56"]) {
          const select=document.createElement("select");
          select.add(new Option(label));
          actions.prepend(select);
        }
        for (const scroll of [0,row.offsetHeight+2,row.offsetHeight+15,copy.scrollHeight]) {
          copy.scrollTop=scroll;
          const viewport=copy.getBoundingClientRect();
          const controls=actions.getBoundingClientRect();
          const top=Math.max(viewport.top,controls.top), bottom=Math.min(viewport.bottom,controls.bottom);
          if (top>=bottom) continue;
          for (const paragraph of copy.querySelectorAll(".line p")) {
            const range=document.createRange();
            range.selectNodeContents(paragraph);
            for (const text of range.getClientRects()) {
              if (text.left<controls.right && text.right>controls.left && text.top<bottom && text.bottom>top) {
                throw new Error(`Transcript text hidden by controls at ${width}px, scroll ${scroll}`);
              }
            }
          }
        }
      }
    }
  } finally { fixture.remove(); }
}
