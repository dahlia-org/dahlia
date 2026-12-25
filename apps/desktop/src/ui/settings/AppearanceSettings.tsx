import { translate } from "../language";
import { useLayoutEffect } from "react";
import { Monitor, Moon, Sun } from "lucide-react";
import { defaultAppearance, defaultMenuBar, readingWidths, type Appearance, type MenuBarPreferences } from "../../contract/appearance";
import { previewAppearance } from "../appearance";
import { SettingRow, SettingsSection } from "./SettingRow";

const themes = [
  {value:"system", label:"自動", Icon:Monitor},
  {value:"light", label:"ライト", Icon:Sun},
  {value:"dark", label:"ダーク", Icon:Moon},
] as const;

type DisplaySettings = Appearance & MenuBarPreferences;
type Props = {settings: DisplaySettings & {calendar:boolean}; update: (change: Partial<DisplaySettings>) => void; disabled: boolean};

export function DisplayLanguage({settings, update}: Pick<Props, "settings" | "update">) {
  return <SettingRow title={translate("表示言語")} description={translate("文字起こしや AI の回答言語は変わりません。")} setting="appearance.language">
    <select name="appLanguage" value={settings.appLanguage} onChange={event=>update({appLanguage:event.target.value as Appearance["appLanguage"]})}>
      <option value="system">{translate("システムに従う")}</option>
      <option value="ja" lang="ja">日本語</option><option value="en" lang="en">English</option>
    </select>
  </SettingRow>;
}

export function AppearanceSettings({settings,update,disabled}: Props) {
  const {appLanguage,theme,textSize,mainWidth,chatWidth,sidebarStyle} = settings;
  useLayoutEffect(()=>{
    previewAppearance({appLanguage,theme,textSize,mainWidth,chatWidth,sidebarStyle});
  }, [appLanguage,theme,textSize,mainWidth,chatWidth,sidebarStyle]);
  useLayoutEffect(()=>()=>previewAppearance(), []);

  return <fieldset className="details appearance" disabled={disabled}>
    <legend>{translate("外観")}</legend>
    <SettingsSection title={translate("テーマ")} description={translate("自動では Mac の外観に合わせます。ほかのウィンドウにもすぐに反映されます。")}>
      <div className="theme-picker" data-setting="appearance.theme" role="group" aria-label={translate("テーマ")}>
        {themes.map(({value,label,Icon})=><button type="button" key={value} aria-pressed={theme===value}
          onClick={()=>update({theme:value})}><Icon/>{translate(label)}</button>)}
      </div>
    </SettingsSection>
    <SettingsSection title={translate("表示")}>
      <SettingRow title={<>{translate("文字サイズ")} <output>{textSize} pt</output></>} setting="appearance.textSize" stacked>
        <input type="range" min={12} max={18} step={1} value={textSize} aria-label={translate("文字サイズ")}
          onChange={event=>update({textSize:event.target.valueAsNumber})}/>
      </SettingRow>
      {(["mainWidth","chatWidth"] as const).map(key=><SettingRow key={key} setting={`appearance.${key}`}
        title={key==="mainWidth" ? translate("会議とページの幅") : translate("チャットの幅")}>
        <select value={settings[key]} onChange={event=>update({[key]:event.target.value})}>
          {Object.entries(readingWidths).map(([value,label])=><option key={value} value={value}>{translate(label)}</option>)}
        </select>
      </SettingRow>)}
      <SettingRow title={translate("サイドバーの会議一覧")} setting="appearance.sidebarStyle">
        <select value={sidebarStyle} onChange={event=>update({sidebarStyle:event.target.value as Appearance["sidebarStyle"]})}>
          <option value="standard">{translate("標準")}</option><option value="compact">{translate("コンパクト")}</option>
        </select>
      </SettingRow>
    </SettingsSection>
    <SettingsSection title={translate("メニューバー")} description={translate("画面共有中も表示されます。録音や文字起こしの間は処理状況を優先します。")}>
      <SettingRow title={translate("今日の予定をメニューに表示")} setting="appearance.menuBar.todayEvents"
        description={!settings.calendar && translate("予定を表示するには「カレンダー」でカレンダーを有効にしてください。")}>
        <input type="checkbox" role="switch" checked={settings.menuBarEvents} onChange={event=>update({menuBarEvents:event.target.checked})}/>
      </SettingRow>
      <SettingRow title={translate("メニューバーに予定名を表示")} setting="appearance.menuBar.eventTitle">
        <input type="checkbox" role="switch" disabled={!settings.menuBarEvents} checked={settings.menuBarTitle} onChange={event=>update({menuBarTitle:event.target.checked})}/>
      </SettingRow>
      <SettingRow title={translate("開始・終了までの残り時間を表示")} setting="appearance.menuBar.countdown">
        <input type="checkbox" role="switch" disabled={!settings.menuBarEvents} checked={settings.menuBarCountdown} onChange={event=>update({menuBarCountdown:event.target.checked})}/>
      </SettingRow>
    </SettingsSection>
    <button type="button" onClick={()=>update({...defaultAppearance,...defaultMenuBar,appLanguage:settings.appLanguage})}>{translate("外観を既定に戻す")}</button>
  </fieldset>;
}
