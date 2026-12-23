import { translate } from "../language";
import { useLayoutEffect } from "react";
import { Monitor, Moon, Sun } from "lucide-react";
import { defaultAppearance, defaultMenuBar, readingWidths, type Appearance, type MenuBarPreferences } from "../../contract/appearance";
import { previewAppearance } from "../appearance";

const themes = [
  {value:"system", label:"自動", Icon:Monitor},
  {value:"light", label:"ライト", Icon:Sun},
  {value:"dark", label:"ダーク", Icon:Moon},
] as const;

type DisplaySettings = Appearance & MenuBarPreferences;
type Props = {settings: DisplaySettings & {calendar:boolean}; update: (change: Partial<DisplaySettings>) => void; disabled: boolean};

export function DisplayLanguage({settings, update}: Pick<Props, "settings" | "update">) {
  return <div>
    <label data-setting="appearance.language">{translate("表示言語")}<select name="appLanguage" value={settings.appLanguage}
      onChange={event=>update({appLanguage:event.target.value as Appearance["appLanguage"]})}>
      <option value="system">{translate("システムに従う")}</option>
      <option value="ja" lang="ja">日本語</option><option value="en" lang="en">English</option>
    </select></label>
    <small>{translate("文字起こしや AI の回答言語は変わりません。")}</small>
  </div>;
}

export function AppearanceSettings({settings,update,disabled}: Props) {
  const {appLanguage,theme,textSize,mainWidth,chatWidth,sidebarStyle} = settings;
  useLayoutEffect(()=>{
    previewAppearance({appLanguage,theme,textSize,mainWidth,chatWidth,sidebarStyle});
  }, [appLanguage,theme,textSize,mainWidth,chatWidth,sidebarStyle]);
  useLayoutEffect(()=>()=>previewAppearance(), []);

  return <><fieldset className="details appearance" disabled={disabled}>
    <legend>{translate("外観")}</legend>
    <div className="theme-picker" data-setting="appearance.theme" role="group" aria-label={translate("テーマ")}>
      {themes.map(({value,label,Icon})=><button type="button" key={value} aria-pressed={theme===value}
        onClick={()=>update({theme:value})}><Icon/>{translate(label)}</button>)}
    </div>
    <small>{translate("自動では Mac の外観に合わせます。保存するとほかのウィンドウにも反映されます。")}</small>
    <label data-setting="appearance.textSize">{translate("文字サイズ")} <output>{textSize} pt</output>
      <input type="range" min={12} max={18} step={1} value={textSize} aria-label={translate("文字サイズ")}
        onChange={event=>update({textSize:event.target.valueAsNumber})}/>
    </label>
    {(["mainWidth","chatWidth"] as const).map(key=><label key={key} data-setting={`appearance.${key}`}>{key==="mainWidth" ? translate("会議とページの幅") : translate("チャットの幅")}
      <select value={settings[key]} onChange={event=>update({[key]:event.target.value})}>
        {Object.entries(readingWidths).map(([value,label])=><option key={value} value={value}>{translate(label)}</option>)}
      </select>
    </label>)}
    <label data-setting="appearance.sidebarStyle">{translate("サイドバーの会議一覧")}<select value={sidebarStyle} onChange={event=>update({sidebarStyle:event.target.value as Appearance["sidebarStyle"]})}>
      <option value="standard">{translate("標準")}</option><option value="compact">{translate("コンパクト")}</option>
    </select></label>
  </fieldset>
  <fieldset className="details" disabled={disabled}>
    <legend>{translate("メニューバー")}</legend>
    <label data-setting="appearance.menuBar.todayEvents"><input type="checkbox" checked={settings.menuBarEvents} onChange={event=>update({menuBarEvents:event.target.checked})}/>{translate("今日の予定をメニューに表示")}</label>
    {!settings.calendar && <small>{translate("予定を表示するには「カレンダー」でカレンダーを有効にしてください。")}</small>}
    <label data-setting="appearance.menuBar.eventTitle"><input type="checkbox" disabled={!settings.menuBarEvents} checked={settings.menuBarTitle} onChange={event=>update({menuBarTitle:event.target.checked})}/>{translate("メニューバーに予定名を表示")}</label>
    <label data-setting="appearance.menuBar.countdown"><input type="checkbox" disabled={!settings.menuBarEvents} checked={settings.menuBarCountdown} onChange={event=>update({menuBarCountdown:event.target.checked})}/>{translate("開始・終了までの残り時間を表示")}</label>
    <small>{translate("画面共有中も表示されます。録音や文字起こしの間は処理状況を優先します。")}</small>
    <button type="button" onClick={()=>update({...defaultAppearance,...defaultMenuBar,appLanguage:settings.appLanguage})}>{translate("外観を既定に戻す")}</button>
  </fieldset></>;
}
