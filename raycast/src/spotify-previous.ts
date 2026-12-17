import { send } from "./notch";

export default async function Command() {
  await send("spotify/previous", { hud: "Previous track" });
}
