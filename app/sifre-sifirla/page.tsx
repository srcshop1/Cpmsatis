import type { Metadata } from "next";
import { Suspense } from "react";
import { AuthPageLoading } from "@/components/auth/auth-page-loading";
import { ResetRequestClient } from "./reset-request-client";

export const metadata: Metadata = { title: "Şifremi Unuttum" };

export default function ResetRequestPage() {
  return (
    <Suspense fallback={<AuthPageLoading />}>
      <ResetRequestClient />
    </Suspense>
  );
}
