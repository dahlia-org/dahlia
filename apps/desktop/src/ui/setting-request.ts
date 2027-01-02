import type { SettingsDestination } from "../contract/setting-navigation";

export type Request = {destination:SettingsDestination; opener?:HTMLElement; resolve:(opened:boolean)=>void};

export function requestSetting(changes:EventTarget,destination:SettingsDestination,opener?:HTMLElement) {
  return new Promise<boolean>(resolve=>{
    const event = new CustomEvent<Request>("revealSetting",{cancelable:true,detail:{destination,opener,resolve}});
    if (changes.dispatchEvent(event)) resolve(false);
  });
}

export function openAISettings(changes:EventTarget,dialog:HTMLDialogElement,close:()=>void,opener?:HTMLElement) {
  // Close the review synchronously, keeping its parent available for the return trip.
  dialog.close();
  close();
  void requestSetting(changes,{page:"providers"},opener);
}
