export function notifyObserver(name:string, notify:()=>unknown) {
  const failed = () => console.warn(`${name} notification unavailable`);
  try {
    const result = notify();
    if (result instanceof Promise) void result.catch(failed);
  } catch { failed(); }
}
