import { createTranslator } from "../language";
import { Moon, Sun } from "@lucide/solid";
import { colorThemes, defaultAppearance, defaultMenuBar, readingWidths, type Appearance, type ColorTheme, type MenuBarPreferences } from "../../contract/appearance";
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

function WindowPreview(props: {scheme:"light" | "dark"; theme:ColorTheme}) {
  return <span class="window-preview" data-scheme={props.scheme} data-color-theme={props.theme}>
    <span class="preview-sidebar"><i/><i/><i/></span>
    <span class="preview-main"><i/><i/><span class="preview-card"><i/><i/><i/></span><span class="preview-composer"><i/><b/></span></span>
  </span>;
}

type DisplaySettings = Appearance & MenuBarPreferences;
type Props = {settings: DisplaySettings & {calendar:boolean}; update: (change: Partial<DisplaySettings>) => void; disabled: boolean};

export function DisplayLanguage(props:Pick<Props, "settings" | "update">) {
  const t=createTranslator();
  const {update}=props;
  return <SettingRow title={t("表示言語")} description={t("文字起こしや AI の回答言語は変わりません。")} setting="appearance.language">
    <select aria-describedby="appearance.language" name="appLanguage" onChange={event=>update({appLanguage:event.currentTarget.value as Appearance["appLanguage"]})}>
      <option value="system" selected={props.settings.appLanguage==="system"}>{t("システムに従う")}</option>
      <option value="ja" selected={props.settings.appLanguage==="ja"} lang="ja">日本語</option><option value="en" selected={props.settings.appLanguage==="en"} lang="en">English</option>
    </select>
  </SettingRow>;
}

export function AppearanceSettings(props:Props) {
  const t=createTranslator();
  const {update}=props;
  return <fieldset class="details appearance" disabled={props.disabled}>
    <legend>{t("外観")}</legend>
    <SettingsSection title={t("配色")} description={t("自動では Mac の外観に合わせます。ほかのウィンドウにもすぐに反映されます。")}>
      <div class="theme-grid" data-setting="appearance.theme" role="radiogroup" aria-label={t("配色")}>
        {themes.map(({value,label})=><label class="theme-option">
          <span class="window-previews" aria-hidden="true">
            {value!=="dark" && <WindowPreview scheme="light" theme={props.settings.lightColorTheme}/>}
            {value!=="light" && <WindowPreview scheme="dark" theme={props.settings.darkColorTheme}/>}
          </span>
          <span class="theme-caption">
            <input type="radio" name="theme" value={value} checked={props.settings.theme===value} onChange={()=>update({theme:value})}/>
            {t(label)}
          </span>
        </label>)}
      </div>
    </SettingsSection>
    <SettingsSection title={t("カラーテーマ")} description={t("左の色見本でライト用、右でダーク用を選びます。テーマ名を押すと両方に適用されます。")}>
      <div class="theme-grid" data-setting="appearance.colorTheme">
        {(Object.entries(colorThemes) as [ColorTheme,string][]).map(([value,name])=><div class="palette-option">
          <div class="color-swatches">
            {swatches.map(({scheme,key,label:mode,Icon})=>{
              const label = ()=>`${name} · ${t(mode)}`;
              const checked = ()=>props.settings[key]===value;
              return <label class="color-swatch" data-color-theme={value} data-scheme={scheme}
                data-setting={checked() ? `appearance.${key}` : undefined} aria-description={label()}>
                <input type="radio" name={key} value={value} aria-label={label()} checked={checked()} onChange={()=>update({[key]:value})}/>
                <Icon aria-hidden="true"/>
              </label>;
            })}
          </div>
          <button type="button" aria-description={t("ライトとダークの両方に適用")}
            onClick={()=>update({lightColorTheme:value,darkColorTheme:value})}>{name}</button>
        </div>)}
      </div>
    </SettingsSection>
    <SettingsSection title={t("表示")}>
      <SettingRow title={<>{t("文字サイズ")} <output>{props.settings.textSize} pt</output></>} setting="appearance.textSize" stacked>
        <input type="range" min={12} max={18} step={1} value={props.settings.textSize} aria-label={t("文字サイズ")}
          onInput={event=>update({textSize:event.currentTarget.valueAsNumber})}/>
      </SettingRow>
      {(["mainWidth","chatWidth"] as const).map(key=><SettingRow setting={`appearance.${key}`}
        title={key==="mainWidth" ? t("会議とページの幅") : t("チャットの幅")}>
        <select onChange={event=>update({[key]:event.currentTarget.value})}>
          {Object.entries(readingWidths).map(([value,label])=><option value={value} selected={props.settings[key]===value}>{t(label)}</option>)}
        </select>
      </SettingRow>)}
      <SettingRow title={t("サイドバーの会議一覧")} setting="appearance.sidebarStyle">
        <select onChange={event=>update({sidebarStyle:event.currentTarget.value as Appearance["sidebarStyle"]})}>
          <option value="standard" selected={props.settings.sidebarStyle==="standard"}>{t("標準")}</option><option value="compact" selected={props.settings.sidebarStyle==="compact"}>{t("コンパクト")}</option>
        </select>
      </SettingRow>
    </SettingsSection>
    <SettingsSection title={t("メニューバー")} description={t("画面共有中も表示されます。録音や文字起こしの間は処理状況を優先します。")}>
      <SettingRow title={t("今日の予定をメニューに表示")} setting="appearance.menuBar.todayEvents"
        description={!props.settings.calendar && t("予定を表示するには「カレンダー」でカレンダーを有効にしてください。")}>
        <input type="checkbox" role="switch" aria-describedby={!props.settings.calendar ? "appearance.menuBar.todayEvents" : undefined} checked={props.settings.menuBarEvents} onChange={event=>update({menuBarEvents:event.currentTarget.checked})}/>
      </SettingRow>
      <SettingRow title={t("メニューバーに予定名を表示")} setting="appearance.menuBar.eventTitle">
        <input type="checkbox" role="switch" disabled={!props.settings.menuBarEvents} checked={props.settings.menuBarTitle} onChange={event=>update({menuBarTitle:event.currentTarget.checked})}/>
      </SettingRow>
      <SettingRow title={t("開始・終了までの残り時間を表示")} setting="appearance.menuBar.countdown">
        <input type="checkbox" role="switch" disabled={!props.settings.menuBarEvents} checked={props.settings.menuBarCountdown} onChange={event=>update({menuBarCountdown:event.currentTarget.checked})}/>
      </SettingRow>
    </SettingsSection>
    <button type="button" onClick={()=>update({...defaultAppearance,...defaultMenuBar,appLanguage:props.settings.appLanguage})}>{t("外観を既定に戻す")}</button>
  </fieldset>;
}
