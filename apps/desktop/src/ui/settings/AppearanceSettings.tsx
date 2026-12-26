import { translate } from "../language";
import { useLayoutEffect } from "react";
import { Moon, Sun } from "lucide-react";
import { colorThemes, defaultAppearance, defaultMenuBar, readingWidths, type Appearance, type ColorTheme, type MenuBarPreferences } from "../../contract/appearance";
import { previewAppearance } from "../appearance";
import { SettingRow, SettingsSection } from "./SettingRow";

const themes = [
  {value:"system", label:"自動"},
  {value:"light", label:"ライト"},
  {value:"dark", label:"ダーク"},
] as const;

function WindowPreview({scheme, theme}: {scheme:"light" | "dark"; theme:ColorTheme}) {
  return <span className="window-preview" data-scheme={scheme} data-color-theme={theme}>
    <span className="preview-sidebar"><i/><i/><i/></span>
    <span className="preview-main"><i/><i/><span className="preview-card"><i/><i/><i/></span><span className="preview-composer"><i/><b/></span></span>
  </span>;
}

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
  const {appLanguage,theme,colorTheme,textSize,mainWidth,chatWidth,sidebarStyle} = settings;
  useLayoutEffect(()=>{
    previewAppearance({appLanguage,theme,colorTheme,textSize,mainWidth,chatWidth,sidebarStyle});
  }, [appLanguage,theme,colorTheme,textSize,mainWidth,chatWidth,sidebarStyle]);
  useLayoutEffect(()=>()=>previewAppearance(), []);

  return <fieldset className="details appearance" disabled={disabled}>
    <legend>{translate("外観")}</legend>
    <SettingsSection title={translate("配色")} description={translate("自動では Mac の外観に合わせます。ほかのウィンドウにもすぐに反映されます。")}>
      <div data-setting="appearance.theme" role="radiogroup" aria-label={translate("配色")}>
        {themes.map(({value,label})=><label key={value} className="theme-option">
          <span className="window-previews" aria-hidden>
            {value==="system" ? <><WindowPreview scheme="light" theme={colorTheme}/><WindowPreview scheme="dark" theme={colorTheme}/></>
              : <WindowPreview scheme={value} theme={colorTheme}/>}
          </span>
          <span className="theme-caption">
            <input type="radio" name="theme" value={value} checked={theme===value} onChange={()=>update({theme:value})}/>
            {translate(label)}
          </span>
        </label>)}
      </div>
    </SettingsSection>
    <SettingsSection title={translate("カラーテーマ")} description={translate("背景、文字、枠線、アクセントの色を、ライトとダークのそれぞれで切り替えます。")}>
      <div className="color-theme-picker" data-setting="appearance.colorTheme" role="radiogroup" aria-label={translate("カラーテーマ")}>
        {(Object.entries(colorThemes) as [ColorTheme,string][]).map(([value,name])=><label key={value} className="theme-option">
          <span className="color-swatches" aria-hidden>
            <span className="color-swatch" data-color-theme={value} data-scheme="light"><Sun/></span>
            <span className="color-swatch" data-color-theme={value} data-scheme="dark"><Moon/></span>
          </span>
          <span className="theme-caption">
            <input type="radio" name="colorTheme" value={value} checked={colorTheme===value} onChange={()=>update({colorTheme:value})}/>
            {name}
          </span>
        </label>)}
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
