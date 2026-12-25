import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from "react";
import { ArrowLeft, ArrowRight, AudioLines, CalendarDays, Check, ChevronRight, KeyRound, ListChecks, Sparkles, X } from "lucide-react";
import type { Preferences } from "../../contract/preferences";
import { calendarName } from "../calendar/coverage";
import { language, translate } from "../language";
import { SettingConflict } from "./SettingsDialog";
import { setupSteps, type SetupProgress, type SetupStep } from "./setup-progress";
import "./setup-guide.css";

const steps = {
  recording: { icon: AudioLines, label: "録音と言語", title: "どんな会話を録音しますか？", detail: "対面ならマイクだけ、オンライン会議なら Mac の音声も選びます。文字起こしはこの Mac で行います。" },
  permissions: { icon: KeyRound, label: "アクセス権", title: "録音に必要なアクセス権", detail: "使う機能だけ許可してください。メモは許可なしで始められます。" },
  providers: { icon: Sparkles, label: "AI と接続", title: "要約やチャットを使う", detail: "任意です。AI を使うと、必要な会議の内容を選んだモデルに送信します。録音や文字起こしに AI の接続は不要です。" },
  calendar: { icon: CalendarDays, label: "カレンダー", title: "予定から会議を始める", detail: "任意です。使う予定表を選ぶとダッシュボードに予定が並びます。予定を表示するだけでは録音は始まりません。" },
  review: { icon: ListChecks, label: "設定の確認", title: "設定を確認しましょう", detail: "項目を選ぶと見直せます。あとから「設定」でも変更できます。" },
} as const;

type Props = {
  progress: SetupProgress;
  settings?: Preferences;
  children: ReactNode;
  pending: string;
  error: string;
  dirty: boolean;
  resolve?: (keepEdits: boolean) => void;
  close: () => void;
  save: (done: () => void) => void;
  discard: () => void;
};

function Review({settings, select}: {settings: Preferences; select: (step: SetupStep) => void}) {
  const sources = { both: "マイクと Mac の音声", mic: "マイクのみ", system: "Mac の音声のみ" } as const;
  const locale = new Intl.DisplayNames(language(), {type: "language"}).of(settings.locale.split("-")[0]!) ?? settings.locale;
  const values = {
    recording: `${translate(sources[settings.source])} · ${settings.recognition.automatic ? translate("自動判定") : locale}`,
    permissions: translate("アクセス権を確認"),
    providers: [settings.enableCodex && "Codex",settings.enableClaude && "Claude",settings.enablePi && "Pi"].filter(Boolean).join(", ") || translate("オフ"),
    calendar: settings.calendar ? calendarName(settings.calendarSource) : translate("オフ"),
  };
  return <div className="setup-review">{setupSteps.map(step => {
    if (step === "review") return null;
    const {icon: Icon, label} = steps[step];
    return <button type="button" key={step} onClick={() => select(step)}>
      <Icon/><strong>{translate(label)}</strong><bdi>{values[step]}</bdi><ChevronRight/>
    </button>;
  })}</div>;
}

export function SetupGuide({progress, settings, children, pending, error, dirty, resolve, close, save, discard}: Props) {
  const dialog = useRef<HTMLDialogElement>(null);
  const heading = useRef<HTMLHeadingElement>(null);
  const confirmation = useRef<HTMLDialogElement>(null);
  const [destination, setDestination] = useState<SetupStep | "pause" | "done">();
  const step = progress.resume ?? setupSteps[0];
  const index = setupSteps.indexOf(step);
  const previous = setupSteps[index - 1];
  const next = setupSteps[index + 1];
  const {title, detail} = steps[step];
  const optional = step === "providers" && !settings?.enableCodex && !settings?.enableClaude && !settings?.enablePi || step === "calendar" && !settings?.calendar;

  useLayoutEffect(() => { dialog.current?.showModal(); }, []);
  useLayoutEffect(() => { heading.current?.focus({preventScroll:true}); }, [step]);
  useEffect(() => { if (!progress.resume) progress.remember(step); }, [progress.resume, progress.remember, step]);

  function move(target: SetupStep | "pause" | "done") {
    if (target !== "pause") progress.remember(target);
    if (target === "pause" || target === "done") close();
  }

  function leave(target: SetupStep | "pause" | "done") {
    if (pending || target === step) return;
    if (dirty || resolve) {
      setDestination(target);
      confirmation.current?.showModal();
      return;
    }
    discard();
    move(target);
  }

  return <dialog className="settings setup-guide" ref={dialog} aria-label={translate("初期設定ガイド")}
    onCancel={event => {
      if (event.target !== event.currentTarget) return;
      event.preventDefault();
      leave("pause");
    }}>
    <div className="setup-top">
      <strong>{translate("初期設定ガイド")}</strong><span>{index + 1} / {setupSteps.length}</span>
      <button type="button" onClick={()=>leave("pause")} disabled={!!pending} aria-label={translate("あとで続ける")}><X/></button>
    </div>
    <div className="setup-steps" role="group" aria-label={translate("初期設定の手順")}>
      {setupSteps.map(item => {
        const {icon: Icon, label} = steps[item];
        return <button type="button" key={item} disabled={!!pending || !settings} onClick={()=>leave(item)}
          aria-current={step === item ? "step" : undefined} aria-label={translate(label)}>
          <Icon/><span>{translate(label)}</span>
        </button>;
      })}
    </div>
    <form className="settings-pages setup-body" id="setup-step" onSubmit={event => {
      event.preventDefault();
      if (!settings || resolve || pending) return;
      const advance = () => move(next ?? "done");
      if (dirty) save(advance); else advance();
    }}>
      <section key={step} data-category={step} aria-labelledby="setup-title">
        <h2 tabIndex={-1} ref={heading} id="setup-title">{translate(title)}</h2>
        <p>{translate(detail)}</p>
        {step === "review" && settings ? <Review settings={settings} select={leave}/> : children}
      </section>
    </form>
    {progress.failed && <small role="alert">{translate("ガイドの位置を記憶できません。保存した設定は残ります。")}</small>}
    {error && <p role="alert">{error}</p>}
    {pending && <p role="status">{pending}</p>}
    {resolve && <SettingConflict resolve={resolve}/>}
    <div className="setup-actions">
      {previous && <button type="button" disabled={!!pending} onClick={()=>leave(previous)}><ArrowLeft/>{translate("戻る")}</button>}
      {next && <button type="button" disabled={!!pending} onClick={()=>leave("done")}>{translate("ガイドを終了")}</button>}
      <button className="setup-next" type="submit" form="setup-step" disabled={!settings || !!pending || !!resolve}>
        {translate(dirty ? "保存して次へ" : !next ? "完了" : optional ? "あとで設定" : "次へ")}{next ? <ArrowRight/> : <Check/>}
      </button>
    </div>
    <dialog ref={confirmation} className="settings" aria-label={translate("未保存の変更")} onClose={()=>setDestination(undefined)}>
      <p>{translate("この手順の未保存の変更を破棄しますか？ すでに保存した設定や接続は残ります。")}</p>
      <div className="actions">
        <button type="button" autoFocus onClick={()=>confirmation.current?.close()}>{translate("キャンセル")}</button>
        <button type="button" onClick={()=>{
          confirmation.current?.close();
          if (destination) { discard(); move(destination); }
        }}>{translate("変更を破棄")}</button>
      </div>
    </dialog>
  </dialog>;
}
