import type { Metadata } from "next";
import { Suspense } from "react";
import { AuthPageLoading } from "@/components/auth/auth-page-loading";
import { DeleteAccountConfirmClient } from "./delete-confirm-client";

export const metadata: Metadata = { title: "Hesabı Sil", robots: { index: false, follow: false } };

export default function DeleteAccountPage() {
  return (
    <Suspense fallback={<AuthPageLoading />}>
      <DeleteAccountConfirmClient />
    </Suspense>
  );
}
