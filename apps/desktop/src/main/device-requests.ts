import type { DeviceRequests, MicrophoneRequests, Permission } from "../contract/media";
import { speechLocale } from "../contract/recognition";
import type { Handlers } from "../contract/request";
import type { Media } from "../platform/media";

const privacyPanes: Record<Permission, string> = {
  microphone: "Microphone", systemAudio: "AudioCapture", screen: "ScreenCapture", calendar: "Calendars",
};

type OpenSettings = (url: string) => boolean;

export function microphoneRequests(media: Pick<Media, "microphones" | "setInputVolume">, open: OpenSettings): Handlers<MicrophoneRequests> {
  let applying = false;
  return {
    microphones: () => media.microphones(),
    setInputVolume: async ({id, useDefault, expected, value}) => {
      if (applying || typeof id !== "string" || !id || id.length > 1024 || id.includes("\0") || typeof useDefault !== "boolean" ||
          ![expected,value].every(level => Number.isFinite(level) && level >= 0 && level <= 1)) {
        throw new Error("入力音量を変更できませんでした。");
      }
      applying = true;
      try { await media.setInputVolume({id, useDefault, expected, value}); }
      finally { applying = false; }
    },
    openSoundInput: () => {
      const sound = "x-apple.systempreferences:com.apple.Sound-Settings.extension";
      if (!open(`${sound}?input`) && !open(sound)) throw new Error("Unable to open System Settings");
    },
  };
}

export function deviceRequests(media: Pick<Media, "permissions" | "captionLanguages">, open: OpenSettings): Handlers<Omit<DeviceRequests, keyof MicrophoneRequests>> {
  return {
    captionLanguages: ({locale,target}) => {
      if (!speechLocale(locale) || (target !== undefined && !speechLocale(target))) {
        throw new Error("字幕の設定を確認してください。");
      }
      return media.captionLanguages({locale,target});
    },
    permissions: () => media.permissions(),
    requestPermission: ({pane}) => {
      if (pane !== "microphone" && pane !== "calendar") throw new Error("Unsupported permission request");
      return media.permissions(pane);
    },
    openPrivacy: ({pane}) => {
      if (!Object.hasOwn(privacyPanes, pane)) throw new Error("Unsupported permission request");
      const privacy = "x-apple.systempreferences:com.apple.preference.security";
      const anchor = `Privacy_${privacyPanes[pane]}`;
      if (pane === "systemAudio" && open(`x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?${anchor}`)) return;
      if (!open(`${privacy}?${anchor}`) && !open(privacy)) throw new Error("Unable to open System Settings");
    },
  };
}
