CREATE TABLE refunds (
  id text PRIMARY KEY,
  order_id bigint NOT NULL REFERENCES orders (id),
  amount_cents integer NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE orders ADD COLUMN refunded_cents integer NOT NULL;
