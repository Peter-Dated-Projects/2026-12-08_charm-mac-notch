import { showToast, Toast } from "@raycast/api";
import { MAX_MINUTES, parseMinutes } from "./minutes";
import { send } from "./notch";

export async function startTimer(text: string | undefined): Promise<void> {
  const parsed = parseMinutes(text);
  if (parsed === "invalid") {
    await showToast({ style: Toast.Style.Failure, title: `Enter whole minutes, 1 to ${MAX_MINUTES}` });
    return;
  }
  if (parsed.minutes === undefined) return send("timer/start", { hud: "Timer started" });
  return send(`timer/start?minutes=${parsed.minutes}`, { hud: `Timer started: ${parsed.minutes} min` });
}
