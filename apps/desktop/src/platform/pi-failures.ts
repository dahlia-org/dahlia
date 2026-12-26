import { ModelFailure, ModelUnavailable } from "../contract/provider";

const messages = {
  signIn:"認証に失敗しました。「AI アカウント」で再ログインするか、詳細設定で Pi の API キーを確認してください。",
  forbidden:"このモデルを使う権限がありません。接続先の管理者に利用権限を確認してください（403）。",
  unavailable:"このモデルは利用できません。別のモデルを選択してください。",
  limited:"モデルの利用上限に達しました。時間をおいて再試行してください（429）。",
  invalidRequest:"モデルがリクエストを受け付けませんでした。入力や推論強度を変更するか、別のモデルを選んでください。",
  service:"接続先のサービスでエラーが発生しました。時間をおいて再試行してください。",
  network:"モデルに接続できませんでした。ネットワークを確認して再試行してください。",
  generation:"モデルが生成を完了できませんでした。",
};

type Failure = {modelFailure:keyof typeof messages};

export function isModelFailure(value:unknown):value is Failure {
  return !!value && typeof value==="object" && Object.keys(value).length===1 && "modelFailure" in value &&
    typeof value.modelFailure==="string" && Object.hasOwn(messages,value.modelFailure);
}

export function modelError({modelFailure}:Failure) {
  const ErrorType=modelFailure==="signIn" || modelFailure==="unavailable" || modelFailure==="forbidden" ? ModelUnavailable : ModelFailure;
  return new ErrorType(messages[modelFailure]);
}
