import { send } from "./notch";

export default async function Command() {
  await send("spotify/next", { hud: "Next track" });
}
