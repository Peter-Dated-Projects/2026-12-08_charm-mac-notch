import { send } from "./notch";

export default async function Command() {
  await send("spotify/playpause", { hud: "Play/Pause" });
}
