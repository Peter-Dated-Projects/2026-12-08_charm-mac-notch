import { LaunchProps } from "@raycast/api";
import { startTimer } from "./timer";

export default async function Command(props: LaunchProps<{ arguments: { minutes?: string } }>) {
  await startTimer(props.arguments.minutes);
}
