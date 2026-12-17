import { send } from "./notch";

export default async function Command() {
  await send("open/files");
}
