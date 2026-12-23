import type {UpdateStatus} from "../contract/updates";

type Driver = {check: () => void; restart: () => void};
type Services = {
  busy: () => boolean;
  lockView: () => Promise<boolean>;
  changed: (status: UpdateStatus) => void;
};

export function appUpdates({busy, lockView, changed}: Services) {
  let status: UpdateStatus = "unavailable";
  let driver: Driver | undefined;
  let pending = false;

  function receive(next: UpdateStatus) {
    status = next;
    changed(status);
    if (next === "ready") void restart().catch(() => {});
  }

  async function restart() {
    if (pending || !driver || status !== "ready") return;
    pending = true;
    try {
      if (busy() || !await lockView() || busy() || status !== "ready") {
        throw new Error("処理と編集を完了し、ダイアログを閉じてから再起動してください。");
      }
      status = "restarting";
      changed(status);
      driver.restart();
    } catch (error) {
      if (status === "restarting") status = "ready";
      changed(status);
      throw error;
    } finally {
      pending = false;
    }
  }

  async function checkForUpdates() {
    if (!driver || status === "unavailable") throw new Error("このビルドでは更新を確認できません。");
    if (status === "ready") return restart();
    if (status !== "restarting") driver.check();
  }

  return {
    get status() { return status; },
    async start(load: (notify: typeof receive) => Promise<Driver | undefined>) {
      try {
        driver = await load(receive);
        if (driver) receive("idle");
      } catch { receive("unavailable"); }
    },
    requests: {updateStatus: () => status, checkForUpdates},
  };
}
