import { useEffect, useEffectEvent, useState, type ReactNode } from "react";
import { requestError, translate } from "../language";

type Props<Result> = {revision: number; load: () => Promise<Result>; children: (result: Result) => ReactNode};

export function ProjectQuery<Result>({revision, load, children}: Props<Result>) {
  const [result, setResult] = useState<Result>();
  const [error, setError] = useState("");
  const [attempt, retry] = useState(0);
  const request = useEffectEvent(load);
  useEffect(() => {
    let active = true;
    setError("");
    request().then(value => { if (active) setResult(value); })
      .catch(reason => { if (active) setError(requestError(reason)); });
    return () => { active = false; };
  }, [revision, attempt]);
  if (error) return <div role="alert" className="actions">{error}<button onClick={() => retry(value => value + 1)}>{translate("再試行")}</button></div>;
  return result === undefined ? <p className="notice" role="status">{translate("読み込み中…")}</p> : children(result);
}
