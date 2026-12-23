export function positionSummaryPopover(panel:HTMLElement,button:HTMLElement) {
  const anchor=button.getBoundingClientRect();
  const left=Math.min(anchor.left,innerWidth-panel.offsetWidth-12);
  const below=anchor.bottom+6;
  const above=anchor.top-panel.offsetHeight-6;
  const top=below+panel.offsetHeight<=innerHeight-12 ? below : above;
  panel.style.left=`${Math.max(12,left)}px`;
  panel.style.top=`${Math.max(12,top)}px`;
}
