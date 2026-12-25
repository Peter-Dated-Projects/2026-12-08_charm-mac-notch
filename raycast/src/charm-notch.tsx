import { Action, ActionPanel, Icon, List } from "@raycast/api";
import { useState } from "react";
import { parseMinutes } from "./minutes";
import { Options, send } from "./notch";
import { startTimer } from "./timer";

type Item = { title: string; icon: Icon; path: string; options?: Options };

const sections: { title: string; items: Item[] }[] = [
  {
    title: "Open",
    items: [
      { title: "Files", icon: Icon.Tray, path: "open/files" },
      { title: "Timer", icon: Icon.Clock, path: "open/timer" },
      { title: "Spotify", icon: Icon.Music, path: "open/spotify" },
      { title: "Weather", icon: Icon.CloudSun, path: "open/weather" },
      { title: "Calendar", icon: Icon.Calendar, path: "open/calendar" },
      { title: "Chat", icon: Icon.SpeechBubble, path: "open/chat" },
        ],
  },
  {
    title: "Timer",
    items: [
      { title: "Pause Timer", icon: Icon.Pause, path: "timer/pause", options: { hud: "Timer paused" } },
      { title: "Resume Timer", icon: Icon.Play, path: "timer/resume", options: { hud: "Timer resumed" } },
      { title: "Cancel Timer", icon: Icon.XMarkCircle, path: "timer/cancel", options: { hud: "Timer cancelled" } },
    ],
  },
  {
    title: "Spotify",
    items: [
      { title: "Play or Pause", icon: Icon.PlayFilled, path: "spotify/playpause", options: { hud: "Play/Pause" } },
      { title: "Next Track", icon: Icon.Forward, path: "spotify/next", options: { hud: "Next track" } },
      { title: "Previous Track", icon: Icon.Rewind, path: "spotify/previous", options: { hud: "Previous track" } },
    ],
  },
  {
    title: "Charm Notch",
    items: [
      { title: "Show Charm Notch", icon: Icon.Eye, path: "show" },
      { title: "Hide Charm Notch", icon: Icon.EyeDisabled, path: "hide" },
      { title: "Settings", icon: Icon.Gear, path: "settings", options: { activate: true } },
    ],
  },
];

/** Typing a number such as 25 turns the first row into "Start 25-Minute Timer". */
export default function Command() {
  const [searchText, setSearchText] = useState("");
  const parsed = parseMinutes(searchText);
  const minutes = parsed === "invalid" ? undefined : parsed.minutes;
  return (
    <List
      searchBarPlaceholder="Search Charm Notch, or type minutes to start a timer"
      onSearchTextChange={setSearchText}
      filtering={{ keepSectionOrder: true }}
    >
      <List.Section title="Timer">
        <List.Item
          title={minutes ? `Start ${minutes}-Minute Timer` : "Start Timer"}
          subtitle={minutes ? undefined : "Remembered length. Type a number for another"}
          icon={Icon.Stopwatch}
          keywords={minutes ? [searchText.trim()] : ["timer", "start"]}
          actions={
            <ActionPanel>
              <Action title="Start Timer" icon={Icon.Stopwatch} onAction={() => startTimer(minutes?.toString())} />
            </ActionPanel>
          }
        />
      </List.Section>
      {sections.map((section) => (
        <List.Section key={section.title} title={section.title}>
          {section.items.map((item) => (
            <List.Item
              key={item.path}
              title={item.title}
              icon={item.icon}
              actions={
                <ActionPanel>
                  <Action title={item.title} icon={item.icon} onAction={() => send(item.path, item.options)} />
                </ActionPanel>
              }
            />
          ))}
        </List.Section>
      ))}
    </List>
  );
}
