import { api } from "./axios";
import { commercialRequest } from "./commercialWorkspace";
import type { AnalyticsResponse } from "@/types/dashboard";

const analyticsDateFormat = new Intl.DateTimeFormat("en-GB", {
  timeZone: "Asia/Kolkata", year: "numeric", month: "2-digit", day: "2-digit",
});

export function analyticsDay(date: Date): string {
  if (!Number.isFinite(date.getTime())) return "";
  const values = Object.fromEntries(analyticsDateFormat.formatToParts(date).map((part) => [part.type, part.value]));
  return `${values.year}-${values.month}-${values.day}`;
}

export const dashboardApi = {
  getAnalytics(from?: string, to?: string, workspace: string | null = null, signal?: AbortSignal): Promise<AnalyticsResponse> {
    const params = new URLSearchParams();
    if (from) params.set("from", from);
    if (to) params.set("to", to);
    return api
      .get<AnalyticsResponse>(`/api/dashboard/analytics/?${params.toString()}`, {
        ...commercialRequest(workspace),
        signal,
      })
      .then((r) => r.data);
  },
};
