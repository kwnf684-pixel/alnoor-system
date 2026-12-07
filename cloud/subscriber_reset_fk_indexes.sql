-- Avoid per-parent scans of dependent tables during subscriber and invoice removal.
create index if not exists alnoor_aged_subscription_fk_idx on public.alnoor_aged_entries(subscription_id);
create index if not exists alnoor_payments_allocated_invoice_fk_idx on public.alnoor_payments(allocated_invoice_id);
create index if not exists outage_review_events_subscription_fk_idx on alnoor_private.outage_review_events(subscription_id);
create index if not exists registration_events_subscription_fk_idx on alnoor_private.registration_events(subscription_id);
