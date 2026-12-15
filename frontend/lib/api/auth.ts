import { LoginRequest, LoginResponse, UserProfile } from "@/types/auth";
import { api } from "./axios";
import { browserSessions, clearBrowserCsrf, coordinateBrowserSession, sessionIdentity } from "./browserSession";

export const authApi = {
  async login(data: LoginRequest): Promise<LoginResponse> {
    if (browserSessions) {
      return coordinateBrowserSession(async () => {
        clearBrowserCsrf();
        try {
          const res = await api.post<LoginResponse>("/api/auth/login/", { ...data, session_mode: "browser" });
          const browserSession = sessionIdentity();
          if (!browserSession) throw new Error("Secure browser session storage is unavailable.");
          return { ...res.data, browserSession };
        } finally {
          clearBrowserCsrf();
        }
      });
    }
    const res = await api.post<LoginResponse>("/api/auth/login/", data);

    return res.data;
  },

  async getProfile(): Promise<UserProfile> {
    const res = await api.get<UserProfile>("/api/auth/profile/");
    return res.data;
  },

  forgotPassword: async (data: { email: string }) => {
    const res = await api.post("/api/auth/forgot-password/", data);
    return res.data;
  },

  resetPassword: async (data: { token: string; password: string }) => {
    const res = await api.post("/api/auth/reset-password/", data);
    return res.data;
  },

  logout() {},
};
