import type { Metadata } from "next";
import { Suspense } from "react";
import { AuthPageLoading } from "@/components/auth/auth-page-loading";
import { ResetConfirmClient } from "./reset-confirm-client";

export const metadata: Metadata = { title: "Şifre Yenile" };

export default function ResetConfirmPage() {
  return (
    <Suspense fallback={<AuthPageLoading />}>
      <ResetConfirmClient />
    </Suspense>
  );
}
