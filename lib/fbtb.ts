/** Kurucuya özel yardımcı bot (FakeMemberTransferBot) */
export const FBTB_ID = "00000000-0000-4000-8000-00000000fb7b";
export const FBTB_TAG = "fbtb";
export const FBTB_COMMAND = "/botmenu";

export type FbtbStatus = {
  members: number;
  pending: number;
  follows: number;
  messages: number;
};

export function isFbtbTag(tag: string | null | undefined) {
  return (tag ?? "").toLowerCase() === FBTB_TAG;
}

export type FbtbDraft = {
  count: string;
  name: string;
  visible: string;
  followTarget: string;
  followCount: string;
  dmTarget: string;
  dmListing: string;
  dmListingLabel: string;
  dmCount: string;
  unfollowTarget: string;
  unfollowCount: string;
  unfollowAll: string;
};

export const EMPTY_DRAFT: FbtbDraft = {
  count: "10",
  name: "",
  visible: "",
  followTarget: "",
  followCount: "10",
  dmTarget: "",
  dmListing: "",
  dmListingLabel: "",
  dmCount: "10",
  unfollowTarget: "",
  unfollowCount: "10",
  unfollowAll: "",
};

export function mergeDraft(raw: unknown): FbtbDraft {
  const source = (raw ?? {}) as Record<string, unknown>;
  const pick = (key: keyof FbtbDraft) => {
    const value = source[key];
    return typeof value === "string" ? value : EMPTY_DRAFT[key];
  };
  return {
    count: pick("count"),
    name: pick("name"),
    visible: pick("visible"),
    followTarget: pick("followTarget"),
    followCount: pick("followCount"),
    dmTarget: pick("dmTarget"),
    dmListing: pick("dmListing"),
    dmListingLabel: pick("dmListingLabel"),
    dmCount: pick("dmCount"),
    unfollowTarget: pick("unfollowTarget"),
    unfollowCount: pick("unfollowCount"),
    unfollowAll: pick("unfollowAll"),
  };
}

export function toNumber(value: string, fallback = 0) {
  const parsed = Number.parseInt(value, 10);
  return Number.isFinite(parsed) ? parsed : fallback;
}
