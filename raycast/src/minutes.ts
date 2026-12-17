/** Timer minutes as Charm Notch accepts them: whole minutes, 1 to 1439 (23 h 59 min). */
export const MAX_MINUTES = 1439;

/** Empty means "use the remembered length". Anything else must be whole minutes in range, or it's rejected. */
export function parseMinutes(text: string | undefined): { minutes?: number } | "invalid" {
  const trimmed = text?.trim() ?? "";
  if (trimmed === "") return {};
  if (!/^\d+$/.test(trimmed)) return "invalid";
  const minutes = Number(trimmed);
  return minutes >= 1 && minutes <= MAX_MINUTES ? { minutes } : "invalid";
}
