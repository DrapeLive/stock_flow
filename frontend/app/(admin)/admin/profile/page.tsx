"use client";
import ProfilePage from "@/components/pages/profile/ProfilePage";
import Link from "next/link";

export default function Profile() {
  return (
    <>
      <ProfilePage />
      <div className="px-6">
        <Link className="underline" href="/admin/tally">Tally integration health</Link>
      </div>
    </>
  );
}
