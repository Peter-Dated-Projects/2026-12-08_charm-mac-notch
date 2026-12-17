import { closeMainWindow, showHUD, showToast, Toast } from "@raycast/api";
import { execFile } from "node:child_process";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);

export type Options = {
  /** Shown once Raycast closes. Without it Raycast just closes. */
  hud?: string;
  /** Brings Charm Notch to the front. Only Settings needs it: everything else must leave focus where it was. */
  activate?: boolean;
};

/** Sends a `charmnotch://` URL. If Charm Notch isn't running, macOS starts it and passes the URL on. */
export async function send(path: string, { hud, activate = false }: Options = {}): Promise<void> {
  const url = `charmnotch://${path}`;
  try {
    await execFileAsync("/usr/bin/open", activate ? [url] : ["-g", url]);
  } catch {
    await showToast({
      style: Toast.Style.Failure,
      title: "Couldn't reach Charm Notch",
      message: "Open Charm Notch once so macOS knows it handles charmnotch:// links.",
    });
    return;
  }
  if (hud) await showHUD(hud);
  else await closeMainWindow();
}
