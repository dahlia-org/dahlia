export function pendingDockEdit() {
  const actions=document.querySelector<HTMLElement>(".side-dock [data-unsaved] [data-edit-actions]");
  if (!actions) return false;
  actions.focus({preventScroll:true});
  return true;
}
