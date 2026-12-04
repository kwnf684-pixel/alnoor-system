create index if not exists alnoor_payment_date_collector_cash_idx on public.alnoor_payments(payment_date,collector_login) include(amount) where payment_method='cash';
create index if not exists alnoor_news_publication_active_idx on public.alnoor_news(publication_date desc) where published and not archived;
