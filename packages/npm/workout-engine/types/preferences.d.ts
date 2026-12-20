export interface PreferenceScope {
  locationId: string;
  roleId: string;
}

export interface AcceptedPreference extends PreferenceScope {
  exerciseId: string;
  expiresAtDay: number;
  direction: "prefer" | "avoid";
}

export interface PreferenceRanking extends PreferenceScope {
  asOfDay: number;
  accepted: AcceptedPreference[];
}

export interface PreferenceRejection extends PreferenceScope {
  exerciseId: string;
  throughDay: number;
}

export type PreferenceReason =
  | "voluntary" | "forced" | "time_limit" | "restriction" | "unavailable_equipment" | "unknown";

interface OpportunityReference {
  opportunityId: string;
  workoutId: string;
  recommendationId: string;
  revision: number;
  day: number;
}

export interface PreferenceOpportunity extends PreferenceScope, OpportunityReference {
  recommendedId?: string | null;
  actualId?: string | null;
  skipped?: boolean;
  recommendedPosition?: number | null;
  actualPosition?: number | null;
  prescriptionEdited?: boolean;
  reason?: PreferenceReason;
}

export interface PreferenceReviewRequest extends PreferenceScope {
  version: 1;
  asOfDay: number;
  exerciseId: string;
  opportunities: PreferenceOpportunity[];
  rejection?: PreferenceRejection | null;
}

export interface PreferenceSource extends OpportunityReference {
  change: "swap" | "skip" | "addition" | "kept" | "missing";
  reordered: boolean;
  prescriptionEdited: boolean;
  reason: PreferenceReason;
  signal: "positive" | "negative" | "neutral" | "excluded" | "suppressed" | "expired";
}

export interface PreferenceReviewResult {
  version: 1;
  positive: number;
  negative: number;
  confidencePercent: number;
  sources: PreferenceSource[];
  proposal?: AcceptedPreference;
  rejection?: PreferenceRejection;
}
