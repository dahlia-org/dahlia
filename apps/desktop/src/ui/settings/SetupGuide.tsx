import { createEffect, createSignal, Show } from "solid-js";
import type { JSX } from "@solidjs/web";
import { ArrowLeft, ArrowRight, AudioLines, CalendarDays, Check, ChevronRight, KeyRound, ListChecks, Sparkles, X } from "@lucide/solid";
import type { Preferences } from "../../contract/preferences";
import { calendarName } from "../calendar/coverage";
import { createLanguage, createTranslator } from "../language";
import { steps, setupSteps, setupStep, type Marker, type SetupStep } from "./setup-steps";
import "./setup-guide.css";

const icons={recording:AudioLines,permissions:KeyRound,providers:Sparkles,calendar:CalendarDays,review:ListChecks};

export function createSetup(workspace:string) {
  const key="setup-guide:"+workspace;
  let initial:Marker|undefined;
  try {initial=setupStep(localStorage.getItem(key));} catch {}
  const [marker,mark]=createSignal(initial);
  const [failed,fail]=createSignal(false);
  const [opened,show]=createSignal(false);
  const resume=()=>{const step=marker();return step==="done" ? undefined : step;};
  function remember(target:Marker) {
    mark(target);
    try {localStorage.setItem(key,target);fail(false);} catch {fail(true);}
  }
  function open() {
    if (!resume()) remember("recording");
    show(true);
  }
  return {marker,failed,resume,opened,open,remember,close:()=>show(false)};
}

type Props={
  step:SetupStep;settings?:Preferences;pending:boolean;conflict:boolean;failed:boolean;
  move:(target:Marker|"pause")=>void;
  children:(target:Exclude<SetupStep,"review">)=>JSX.Element;
};

export function SetupGuide(props:Props) {
  const t=createTranslator(),language=createLanguage();
  const index=()=>setupSteps.indexOf(props.step);
  const next=()=>setupSteps[index()+1];
  const previous=()=>setupSteps[index()-1];
  const optional=()=>props.step==="calendar" && !props.settings?.calendar;
  let heading!:HTMLHeadingElement;
  createEffect(()=>props.step,()=>heading.focus({preventScroll:true}));
  function summary(step:Exclude<SetupStep,"review">,settings:Preferences) {
    switch (step) {
      case "recording": {
        const sources={both:"マイクと Mac の音声",mic:"マイクのみ",system:"Mac の音声のみ"} as const;
        const locale=new Intl.DisplayNames(language(),{type:"language"}).of(settings.locale.split("-")[0]!) ?? settings.locale;
        return t(sources[settings.source])+" · "+(settings.recognition.automatic ? t("自動判定") : locale);
      }
      case "permissions": return t("アクセス権を確認");
      case "providers": return t("AI アカウントを確認");
      case "calendar": return settings.calendar ? calendarName(settings.calendarSource) : t("オフ");
    }
  }
  return <>
    <div class="setup-top">
      <strong>{t("初期設定ガイド")}</strong><span>{index()+1} / {setupSteps.length}</span>
      <button type="button" disabled={props.pending} onClick={()=>props.move("pause")} aria-label={t("あとで続ける")}><X/></button>
    </div>
    <div class="setup-steps" role="group" aria-label={t("初期設定の手順")}>
      {setupSteps.map(item=>{
        const Icon=icons[item];
        return <button type="button" disabled={props.pending || !props.settings} onClick={()=>props.move(item)}
          aria-current={props.step===item ? "step" : undefined} aria-label={t(steps[item].label)}>
          <Icon/><span>{t(steps[item].label)}</span>
        </button>;
      })}
    </div>
    <form class="settings-pages setup-body" id="setup-step" onSubmit={event=>{
      event.preventDefault();
      if (props.settings && !props.conflict && !props.pending) props.move(next() ?? "done");
    }}>
      <Show when={props.step} keyed>{step=>
        <section data-category={step} aria-labelledby="setup-title">
          <h2 tabindex={-1} ref={heading} id="setup-title">{t(steps[step].title)}</h2>
          <p>{t(steps[step].detail)}</p>
          <Show when={props.settings}>{settings=>step==="review" ?
            <div class="setup-review">{setupSteps.map(item=>{
              if (item==="review") return null;
              const Icon=icons[item];
              return <button type="button" disabled={props.pending} onClick={()=>props.move(item)}>
                <Icon/><strong>{t(steps[item].label)}</strong><bdi>{summary(item,settings())}</bdi><ChevronRight/>
              </button>;
            })}</div> : props.children(step)}</Show>
        </section>}
      </Show>
    </form>
    {props.failed && <small role="alert">{t("ガイドの位置を記憶できません。保存した設定は残ります。")}</small>}
    <div class="setup-actions">
      {previous() && <button type="button" disabled={props.pending} onClick={()=>props.move(previous()!)}><ArrowLeft/>{t("戻る")}</button>}
      {next() && <button type="button" disabled={props.pending} onClick={()=>props.move("done")}>{t("ガイドを終了")}</button>}
      <button class="setup-next" type="submit" form="setup-step" disabled={!props.settings || props.pending || props.conflict}>
        {t(!next() ? "完了" : optional() ? "あとで設定" : "次へ")}{next() ? <ArrowRight/> : <Check/>}
      </button>
    </div>
  </>;
}
