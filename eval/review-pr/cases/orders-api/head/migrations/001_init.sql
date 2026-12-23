-- orders holds about 40 million rows in production.
CREATE TABLE orders (
  id bigserial PRIMARY KEY,
  customer_id bigint NOT NULL,
  status text NOT NULL,
  total_cents integer NOT NULL,
  payment_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE customers (id bigserial PRIMARY KEY, email text NOT NULL, name text NOT NULL);
CREATE TABLE audit_log (
  id bigserial PRIMARY KEY,
  actor_id bigint NOT NULL,
  action text NOT NULL,
  subject_id bigint NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
