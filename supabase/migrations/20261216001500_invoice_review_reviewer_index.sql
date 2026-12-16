-- Cover the reviewer foreign key for efficient user deletion checks and joins.
create index if not exists source_document_extraction_reviews_reviewer_user_idx
  on public.source_document_extraction_reviews(reviewer_user_id);
