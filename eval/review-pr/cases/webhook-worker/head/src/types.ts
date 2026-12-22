export interface Endpoint {
  id: string;
  url: string;
  secret: string;
  ownerEmail: string;
}

export interface Job {
  id: string;
  endpoint: Endpoint;
  payload: string;
  attempts: number;
  status: "pending" | "sent" | "failed";
  lastError?: string;
  nextTryAt?: number;
  createdAt: string;
}
