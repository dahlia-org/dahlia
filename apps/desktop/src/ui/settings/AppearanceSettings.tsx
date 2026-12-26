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

const swatches = [
  {scheme:"light", key:"lightColorTheme", label:"ライト", Icon:Sun},
  {scheme:"dark", key:"darkColorTheme", label:"ダーク", Icon:Moon},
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
  const {appLanguage,theme,lightColorTheme,darkColorTheme,textSize,mainWidth,chatWidth,sidebarStyle} = settings;
  useLayoutEffect(()=>{
    previewAppearance({appLanguage,theme,lightColorTheme,darkColorTheme,textSize,mainWidth,chatWidth,sidebarStyle});
  }, [appLanguage,theme,lightColorTheme,darkColorTheme,textSize,mainWidth,chatWidth,sidebarStyle]);
  useLayoutEffect(()=>()=>previewAppearance(), []);

  return <fieldset className="details appearance" disabled={disabled}>
    <legend>{translate("外観")}</legend>
    <SettingsSection title={translate("配色")} description={translate("自動では Mac の外観に合わせます。ほかのウィンドウにもすぐに反映されます。")}>
      <div className="theme-grid" data-setting="appearance.theme" role="radiogroup" aria-label={translate("配色")}>
        {themes.map(({value,label})=><label key={value} className="theme-option">
          <span className="window-previews" aria-hidden>
            {value!=="dark" && <WindowPreview scheme="light" theme={lightColorTheme}/>}
            {value!=="light" && <WindowPreview scheme="dark" theme={darkColorTheme}/>}
          </span>
          <span className="theme-caption">
            <input type="radio" name="theme" value={value} checked={theme===value} onChange={()=>update({theme:value})}/>
            {translate(label)}
          </span>
        </label>)}
      </div>
    </SettingsSection>
    <SettingsSection title={translate("カラーテーマ")} description={translate("左の色見本でライト用、右でダーク用を選びます。テーマ名を押すと両方に適用されます。")}>
      <div className="theme-grid" data-setting="appearance.colorTheme">
        {(Object.entries(colorThemes) as [ColorTheme,string][]).map(([value,name])=><div key={value} className="palette-option">
          <div className="color-swatches">
            {swatches.map(({scheme,key,label:mode,Icon})=>{
              const label = `${name} · ${translate(mode)}`;
              const checked = settings[key]===value;
              return <label key={scheme} className="color-swatch" data-color-theme={value} data-scheme={scheme}
                data-setting={checked ? `appearance.${key}` : undefined} aria-description={label}>
                <input type="radio" name={key} value={value} aria-label={label} checked={checked} onChange={()=>update({[key]:value})}/>
                <Icon aria-hidden/>
              </label>;
            })}
          </div>
          <button type="button" aria-description={translate("ライトとダークの両方に適用")}
            onClick={()=>update({lightColorTheme:value,darkColorTheme:value})}>{name}</button>
        </div>)}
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
