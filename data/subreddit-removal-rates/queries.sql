-- Strandline Research, report 3: which subreddits remove brand-mention comments, and how fast
-- Every CSV in this folder was produced by the query that follows its "-- @csv" line.
-- Database: PostgreSQL (Supabase) of a Reddit marketing service. Read-only SELECT queries.
--
-- Tables:
--   posted_comments          one row per assigned Reddit comment. Used columns: channel, status,
--                            posted_date (Eastern posting day), created_at (assignment released),
--                            worker_comment_url (link to the placed comment; tested for presence only),
--                            subreddit, client_id (counted, never exported), late_removal_detected_at,
--                            last_verification_attempt_at, subreddit_subscribers.
--   sheet_verification_runs  one row per first-check run (target_date = posting day).
--   sheet_verification_rows  one row per comment checked in a run (verdict, check time).
--   subreddits_safety        per-subreddit record; member_count is used for size only.
--
-- Sample: channel = 'reddit' (comments, not posts), posted 2026-07-16 to 2026-09-16, a link to the
-- placed comment on file, and a first-check verdict (status 'verified' or 'removed').
-- Outcome within the follow-up week:
--   removed at first check : status = 'removed' and no later-removal stamp
--   removed later          : late_removal_detected_at is set (found removed by a nightly re-check)
--   still visible          : status = 'verified' and no later-removal stamp
-- Client ids are used only for counts. Comment text is only tested for a web link (overall.csv) and never
-- exported. No URLs, usernames or keywords are exported.

-- @csv overall.csv
with c as (
  select p.posted_date, lower(p.subreddit) sub, p.client_id, p.last_verification_attempt_at,
    (p.comment_text ~* '(https?://|www[.])') has_link,
    case when p.late_removal_detected_at is not null then 'later'
         when p.status = 'removed' then 'first' else 'visible' end outcome
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-16'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
)
select count(*) as comments,
  count(distinct sub) as subreddits,
  count(distinct client_id) as brands,
  min(posted_date) as first_posting_day,
  max(posted_date) as last_posting_day,
  count(*) filter (where outcome = 'first') as removed_by_first_check,
  count(*) filter (where outcome = 'later') as removed_after_first_check,
  count(*) filter (where outcome <> 'visible') as removed_within_week,
  count(*) filter (where outcome <> 'first') as passed_first_check,
  count(*) filter (where outcome = 'visible') as still_visible,
  round(100.0 * count(*) filter (where outcome <> 'visible') / count(*), 1) as removal_rate_pct,
  round(100.0 * count(*) filter (where outcome = 'first') / count(*), 1) as removed_by_first_check_pct,
  round(100.0 * count(*) filter (where outcome = 'later') / count(*), 1) as removed_after_first_check_pct,
  round(100.0 * count(*) filter (where outcome = 'later') / count(*) filter (where outcome <> 'first'), 1) as removed_later_pct_of_first_check_survivors,
  count(*) filter (where outcome = 'visible'
    and (last_verification_attempt_at at time zone 'America/New_York')::date - posted_date = 6) as still_visible_checked_night_6,
  count(*) filter (where has_link) as comments_with_link
from c;

-- @csv time-to-removal.csv
with fc as (
  select s.posted_comment_id::uuid id, min(s.created_at) t
  from sheet_verification_rows s join sheet_verification_runs r on r.id = s.run_id
  where r.target_date between '2026-07-14' and '2026-09-18' and s.row_kind = 'sheet_row'
    and s.posted_comment_id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and (s.verification_result in ('verified','removed') or s.verification_result like 'verified%')
  group by 1
),
c as (
  select p.id, p.posted_date, p.created_at, p.status, p.late_removal_detected_at, p.last_verification_attempt_at
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-16'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
),
d as (
  select case when c.late_removal_detected_at is not null
              then (c.late_removal_detected_at at time zone 'America/New_York')::date - c.posted_date
              else 0 end as k,
    extract(epoch from (case when c.late_removal_detected_at is not null then c.late_removal_detected_at
                             else coalesce(fc.t, c.last_verification_attempt_at) end) - c.created_at) / 3600 as hours
  from c left join fc on fc.id = c.id
  where c.status = 'removed' or c.late_removal_detected_at is not null
),
g as (
  select k, count(*) as removed, percentile_cont(0.5) within group (order by hours) as med_hours
  from d group by k
)
select
  case when k = 0 then 'First check, same afternoon' else 'Night ' || k || ' re-check' end as check_point,
  removed,
  round(100.0 * removed / sum(removed) over (), 1) as share_of_removed_pct,
  round(100.0 * sum(removed) over (order by k) / sum(removed) over (), 1) as cumulative_share_pct,
  round(med_hours::numeric, 1) as median_hours_after_assignment
from g order by k;

-- @csv first-check-timing.csv
-- Hours from assignment release (created_at) to the first check, for comments matched to a check run.
with fc as (
  select s.posted_comment_id::uuid id, min(s.created_at) t
  from sheet_verification_rows s join sheet_verification_runs r on r.id = s.run_id
  where r.target_date between '2026-07-14' and '2026-09-18' and s.row_kind = 'sheet_row'
    and s.posted_comment_id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and (s.verification_result in ('verified','removed') or s.verification_result like 'verified%')
  group by 1
),
h as (
  select extract(epoch from fc.t - p.created_at) / 3600 as hours
  from posted_comments p join fc on fc.id = p.id
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-16'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
)
select count(*) as comments_matched_to_first_check,
  round(percentile_cont(0.1) within group (order by hours)::numeric, 1) as p10_hours,
  round(percentile_cont(0.5) within group (order by hours)::numeric, 1) as median_hours,
  round(percentile_cont(0.9) within group (order by hours)::numeric, 1) as p90_hours
from h;

-- @csv weekly.csv
with c as (
  select p.posted_date, lower(p.subreddit) sub, p.client_id,
    case when p.late_removal_detected_at is not null then 'later'
         when p.status = 'removed' then 'first' else 'visible' end outcome
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-16'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
)
select to_char(date '2026-07-16' + 7 * ((posted_date - date '2026-07-16') / 7), 'Mon DD') as week_starting,
  (date '2026-07-16' + 7 * ((posted_date - date '2026-07-16') / 7))::text as week_start_date,
  count(*) as comments,
  count(distinct sub) as subreddits,
  round(100.0 * count(*) filter (where outcome = 'first') / count(*), 1) as removed_by_first_check_pct,
  round(100.0 * count(*) filter (where outcome <> 'visible') / count(*), 1) as removed_within_week_pct
from c group by 1, 2 order by 2;

-- @csv subreddit-size.csv
-- Members: the latest subscriber count the service recorded for the subreddit (Feb to Jul 2026),
-- else subreddits_safety.member_count. The two sources agree closely where both exist.
with h as (
  select distinct on (lower(subreddit)) lower(subreddit) sub, subreddit_subscribers members
  from posted_comments where subreddit_subscribers > 0 and posted_date >= '2026-02-01'
  order by lower(subreddit), posted_date desc, created_at desc
),
s as (select lower(name) sub, max(member_count) members from subreddits_safety where member_count > 0 group by 1),
c as (
  select lower(p.subreddit) sub, coalesce(h.members, s.members) members,
    case when p.late_removal_detected_at is not null then 'later'
         when p.status = 'removed' then 'first' else 'visible' end outcome
  from posted_comments p
  left join h on h.sub = lower(p.subreddit) left join s on s.sub = lower(p.subreddit)
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-16'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
),
b as (
  select *, case when members is null then 5 when members < 10000 then 1 when members < 100000 then 2
                 when members < 1000000 then 3 else 4 end as band
  from c
)
select
  case band when 1 then 'Under 10,000 members' when 2 then '10,000 to 99,999' when 3 then '100,000 to 999,999'
            when 4 then '1 million or more' else 'Size not recorded' end as subreddit_size,
  count(distinct sub) as subreddits,
  count(*) as comments,
  round(100.0 * count(*) filter (where outcome = 'first') / count(*), 1) as removed_by_first_check_pct,
  round(100.0 * count(*) filter (where outcome <> 'visible') / count(*), 1) as removal_rate_pct
from b group by band order by band;

-- @csv subreddit-volume.csv
with c as (
  select lower(p.subreddit) sub,
    case when p.late_removal_detected_at is not null or p.status = 'removed' then 1 else 0 end removed
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-16'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
),
s as (select sub, count(*) n, sum(removed) r from c group by sub),
t as (select case when n = 1 then 1 when n < 10 then 2 when n < 30 then 3 else 4 end tier, n, r from s)
select
  case tier when 1 then '1 comment' when 2 then '2 to 9 comments' when 3 then '10 to 29 comments' else '30 or more comments' end as comments_in_subreddit,
  count(*) as subreddits,
  sum(n) as comments,
  round(100.0 * sum(r) / sum(n), 1) as removal_rate_pct
from t group by tier order by tier;

-- @csv subreddits.csv
-- Named only when a subreddit has 30+ comments from 3+ brands and no single brand has more than half of them.
-- median_hours_to_removal: hours from assignment release to the check that first found the comment removed
-- (an upper bound on how long the comment stayed up). interval_*: 95% Wilson interval of removal_rate_pct.
with fc as (
  select s.posted_comment_id::uuid id, min(s.created_at) t
  from sheet_verification_rows s join sheet_verification_runs r on r.id = s.run_id
  where r.target_date between '2026-07-14' and '2026-09-18' and s.row_kind = 'sheet_row'
    and s.posted_comment_id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and (s.verification_result in ('verified','removed') or s.verification_result like 'verified%')
  group by 1
),
c as (
  select p.subreddit raw, lower(p.subreddit) sub, p.client_id,
    case when p.late_removal_detected_at is not null or p.status = 'removed' then 1 else 0 end removed,
    case when p.late_removal_detected_at is not null or p.status = 'removed' then
      extract(epoch from coalesce(p.late_removal_detected_at, fc.t, p.last_verification_attempt_at) - p.created_at) / 3600 end hours,
    case when p.status = 'removed' and p.late_removal_detected_at is null then 1 else 0 end removed_first
  from posted_comments p left join fc on fc.id = p.id
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-16'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
),
bc as (select sub, client_id, count(*) n from c group by 1, 2),
elig as (select sub from bc group by sub having sum(n) >= 30 and count(*) >= 3 and max(n) <= 0.5 * sum(n)),
agg as (
  select sub, mode() within group (order by raw) display, count(*) n, count(distinct client_id) brands,
    sum(removed) r, sum(removed_first) r_first,
    percentile_cont(0.5) within group (order by hours) filter (where removed = 1) med_h
  from c join elig using (sub) group by sub
)
select 'r/' || display as subreddit, n as comments, brands, r as removed,
  round(100.0 * r / n, 1) as removal_rate_pct,
  round(100.0 * ((r::numeric / n + 1.92 / n) - 1.96 * sqrt((r::numeric / n) * (1 - r::numeric / n) / n + 0.9604 / (n * n))) / (1 + 3.8416 / n), 1) as interval_low_pct,
  round(100.0 * ((r::numeric / n + 1.92 / n) + 1.96 * sqrt((r::numeric / n) * (1 - r::numeric / n) / n + 0.9604 / (n * n))) / (1 + 3.8416 / n), 1) as interval_high_pct,
  r_first as removed_by_first_check,
  round(med_h::numeric, 1) as median_hours_to_removal
from agg order by removal_rate_pct, n desc;

-- @csv subreddit-spread.csv
-- All subreddits with 30+ comments (named or not): how far their removal rates spread, against the
-- spread that sample size alone would produce around the pooled rate.
with c as (
  select lower(p.subreddit) sub, p.client_id,
    case when p.late_removal_detected_at is not null or p.status = 'removed' then 1 else 0 end removed
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-16'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
),
bc as (select sub, client_id, count(*) n from c group by 1, 2),
s as (select sub, sum(n) n, count(*) brands, max(n) top from bc group by sub having sum(n) >= 30),
r as (select c.sub, sum(c.removed) r from c join s using (sub) group by c.sub),
j as (select s.*, r.r, r.r::numeric / s.n rate from s join r using (sub)),
p as (select sum(r)::numeric / sum(n) pooled from j)
select count(*) as subreddits_30_plus,
  sum(n) as comments,
  count(*) filter (where brands >= 3 and top <= 0.5 * n) as named_in_report,
  count(*) filter (where brands = 1) as single_brand_subreddits,
  round(100 * (select pooled from p), 1) as pooled_removal_rate_pct,
  round(100 * min(rate), 1) as lowest_rate_pct,
  round(100 * max(rate), 1) as highest_rate_pct,
  round(100 * stddev_pop(rate), 1) as observed_sd_points,
  round(100 * sqrt(avg((select pooled from p) * (1 - (select pooled from p)) / n)), 1) as sd_expected_from_sample_size_points,
  round(sum((r - n * (select pooled from p))^2 / (n * (select pooled from p) * (1 - (select pooled from p)))), 1) as chi_square,
  count(*) - 1 as degrees_of_freedom
from j;

-- @csv september-breadth.csv
-- Subreddits with 5+ comments in both periods: 30 Jul to 2 Sep, and 3 Sep to 16 Sep.
with c as (
  select lower(p.subreddit) sub, case when p.posted_date >= '2026-09-03' then 'sep' else 'before' end period,
    case when p.late_removal_detected_at is not null or p.status = 'removed' then 1 else 0 end removed
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-07-30' and '2026-09-16'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
),
s as (
  select sub,
    count(*) filter (where period = 'before') n_b, avg(removed) filter (where period = 'before') r_b,
    count(*) filter (where period = 'sep') n_s, avg(removed) filter (where period = 'sep') r_s
  from c group by sub
)
select count(*) as subreddits,
  count(*) filter (where r_s > r_b) as rate_rose,
  count(*) filter (where r_s <= r_b) as rate_same_or_fell,
  round(100.0 * count(*) filter (where r_s > r_b) / count(*), 1) as rose_pct,
  round(100 * percentile_cont(0.5) within group (order by r_b)::numeric, 1) as median_rate_before_pct,
  round(100 * percentile_cont(0.5) within group (order by r_s)::numeric, 1) as median_rate_september_pct
from s where n_b >= 5 and n_s >= 5;
