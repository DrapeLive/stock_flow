export type Role = "ADMIN" | "AGENT";
export type Business = "gents" | "kids";

export interface LoginRequest {
  username?: string;
  email?: string;
  password: string;
}

export interface LoginResponse {
  access?: string;
  refresh?: string;
  browserSession?: string;
  role: Role;
  user_id: number;
  brand_id?: number | null;
  username?: string;
  email?: string;
  business?: Business | null;
  is_superuser: boolean;
}

export interface AuthUser {
  id: number;
  brand_id?: number | null;
  role: Role;
  username?: string;
  email?: string;
  business?: Business | null;
  is_superuser: boolean;
}

export interface UserProfile {
  id: number;
  username: string;
  display_name?: string;
  email: string;
  role: Role;
  business?: Business | null;
  is_superuser: boolean;
}
