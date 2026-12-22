-- Strandline Research, report 6: brand-mention comments on Reddit, removals by posting month, July to September 2026
-- Every CSV in this folder was produced by the query that follows its "-- @csv" line. Pulled 29 September 2026.
-- Database: PostgreSQL (Supabase) of a Reddit marketing service. Read-only SELECT queries, run as a read-only user.
--
-- Tables:
--   posted_comments          one row per assigned Reddit comment. Used columns: channel, status,
--                            posted_date (Eastern posting day), created_at (assignment released),
--                            worker_comment_url (link to the placed comment; tested for presence only),
--                            subreddit, client_id (counted, never exported), late_removal_detected_at,
--                            last_verification_attempt_at, initial_verified (first verdict, for comments that
--                            reappeared), worker_reddit_author (posting account; counted, never exported).
--   sheet_verification_runs  one row per same-day check run (target_date = posting day).
--   sheet_verification_rows  one row per comment checked in a run (verdict, check time).
--
-- Sample (same rules as report 3, window extended): channel = 'reddit' (comments, not posts), posted 2026-07-16
-- to 2026-09-22, a link to the placed comment on file, and a same-day check verdict (status 'verified' or 'removed').
-- 16 July: the nightly re-check began on 14 July and a fix for mismatched comment links went live on 15 July.
-- 22 September: the last posting day whose six nightly re-checks had all run by the morning of 29 September.
-- Outcome within the follow-up week:
--   removed at the same-day check : status = 'removed' (such rows never carry a later-removal stamp)
--   removed later                 : late_removal_detected_at is set (found removed by a nightly re-check)
--   still up after a week         : status = 'verified' and no later-removal stamp
-- Client ids are used only for counts. No comment text, URLs, usernames or keywords are exported.

-- @csv overall.csv
with c as (
  select p.posted_date, lower(p.subreddit) sub, p.client_id, p.last_verification_attempt_at, p.initial_verified,
    case when p.late_removal_detected_at is not null then 'later'
         when p.status = 'removed' then 'first' else 'up' end outcome
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-22'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
)
select count(*) as comments,
  count(distinct sub) as subreddits,
  count(distinct client_id) as brands,
  min(posted_date) as first_posting_day,
  max(posted_date) as last_posting_day,
  count(*) filter (where outcome = 'first') as removed_at_same_day_check,
  count(*) filter (where outcome <> 'first') as passed_same_day_check,
  count(*) filter (where outcome = 'later') as removed_later,
  count(*) filter (where outcome <> 'up') as removed_within_week,
  count(*) filter (where outcome = 'up') as still_up_after_week,
  round(100.0 * count(*) filter (where outcome <> 'first') / count(*), 1) as passed_same_day_check_pct,
  round(100.0 * count(*) filter (where outcome = 'up') / count(*), 1) as still_up_after_week_pct,
  round(100.0 * count(*) filter (where outcome <> 'up') / count(*), 1) as removed_within_week_pct,
  round(100.0 * count(*) filter (where outcome = 'later') / count(*) filter (where outcome <> 'first'), 1) as removed_later_pct_of_passed,
  count(*) filter (where outcome = 'up'
    and (last_verification_attempt_at at time zone 'America/New_York')::date - posted_date = 6) as still_up_confirmed_night_6,
  -- failed the same-day check, then reappeared at a nightly re-check (e.g. a held comment approved later); counted as passing
  count(*) filter (where outcome <> 'first' and initial_verified is false) as failed_same_day_then_reappeared
from c;

-- @csv monthly.csv
with c as (
  select p.posted_date, lower(p.subreddit) sub, p.client_id,
    case when p.late_removal_detected_at is not null then 'later'
         when p.status = 'removed' then 'first' else 'up' end outcome
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-22'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
)
select case extract(month from posted_date) when 7 then 'July (16 to 31)' when 8 then 'August' else 'September (1 to 22)' end as posting_month,
  count(*) as comments,
  count(distinct sub) as subreddits,
  count(distinct client_id) as brands,
  round(100.0 * count(*) filter (where outcome = 'first') / count(*), 1) as "removed_at_same-day_check_pct",
  count(*) filter (where outcome <> 'first') as "passed_same-day_check",
  round(100.0 * count(*) filter (where outcome = 'later') / count(*) filter (where outcome <> 'first'), 1) as of_those_passing_removed_later_pct,
  round(100.0 * count(*) filter (where outcome = 'later') / count(*), 1) as removed_later_pct,
  round(100.0 * count(*) filter (where outcome <> 'up') / count(*), 1) as removed_within_a_week_pct,
  round(100.0 * count(*) filter (where outcome = 'up') / count(*), 1) as still_up_after_a_week_pct
from c group by extract(month from posted_date) order by extract(month from posted_date);

-- @csv still-up-by-check.csv
-- Share of comments still up at each check, by posting month. A comment removed at the same-day check is
-- down from the first row on; a later removal is dated by the night it was first found (nights 1 to 6 after the posting day).
with c as (
  select extract(month from p.posted_date)::int m,
    case when p.late_removal_detected_at is not null then (p.late_removal_detected_at at time zone 'America/New_York')::date - p.posted_date
         when p.status = 'removed' then 0 else 99 end removed_at
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-22'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
),
k as (select generate_series(0, 6) k)
select case k.k when 0 then 'Same-day check' else 'Night ' || k.k end as check_point,
  round(100.0 * count(*) filter (where m = 7 and removed_at > k.k) / count(*) filter (where m = 7), 1) as july_pct,
  round(100.0 * count(*) filter (where m = 8 and removed_at > k.k) / count(*) filter (where m = 8), 1) as august_pct,
  round(100.0 * count(*) filter (where m = 9 and removed_at > k.k) / count(*) filter (where m = 9), 1) as september_pct,
  round(100.0 * count(*) filter (where removed_at > k.k) / count(*), 1) as all_months_pct
from k cross join c group by k.k order by k.k;

-- @csv daily.csv
with c as (
  select p.posted_date,
    case when p.late_removal_detected_at is not null then 'later'
         when p.status = 'removed' then 'first' else 'up' end outcome
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-22'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
)
select posted_date::text as posting_day,
  count(*) as comments,
  round(100.0 * count(*) filter (where outcome = 'first') / count(*), 1) as removed_at_same_day_check_pct,
  round(100.0 * count(*) filter (where outcome <> 'up') / count(*), 1) as removed_within_week_pct
from c group by posted_date order by posted_date;

-- @csv topics.csv
-- Subreddits grouped by name with the patterns below. A group is reported when its comments came from at least
-- 5 brands and no brand accounts for more than half of them; every other subreddit is counted under
-- "All other subreddits". Rates are the share removed within a week, 16 July to 31 August and 1 to 22 September.
with c as (
  select lower(p.subreddit) sub, p.client_id, (p.posted_date >= '2026-09-01') sep,
    case when p.late_removal_detected_at is not null or p.status = 'removed' then 1 else 0 end removed
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-22'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
),
t as (
  select c.*,
    case
        when sub ~ '(legal|lawyer|attorney|lawsuit|lawfirm|^law$|lawschool|personalinjury|divorce|immigration|custody)' then 'Legal'
        when sub ~ '(^ai_|_ai$|^ai$|^ai(tools|writing|assisted|tubers|gamedev|jailbreak|agents|video|search|coding)|^llm|llm$|llmdevs|localllm|gpt|chatbot|artificial|machinelearning|writingwithai|agentic)' then 'AI tools'
        when sub ~ '(saas|startup|entrepreneur|smallbusiness|b2b|^sales|_sales|salesforce|salestechniques|salesoperations|salesengineers|marketing|^crm|gtm|founder|growthhack|analytics|nocode|^automation$|coldemail|leadgen|^seo|seo$|agency|business|ecommerce|dropship|buildinpublic)' then 'SaaS and B2B'
        when sub ~ '(glp|semaglutide|tirzepatide|retatrutide|mounjaro|wegovy|ozempic|zepbound|weightloss|bariatric|gastricbypass)' then 'GLP-1 and weight loss'
        when sub ~ '(supplement|noot|vitamin|biohack|peptide|longevity|herbalism|nutraceutical)' then 'Supplements'
        when sub ~ '(fitness|running|^runners|runners$|marathon|crossfit|gym|weightlifting|weighttraining|kettlebell|bodyweight|triathlon|athlete|workout|climbharder)' then 'Fitness'
        when sub ~ '(travel|flight|airline|airways|^cruises?$|cruisefans|cruises$|honeymoon|^visiting|backpacking)' then 'Travel'
        when sub ~ '(financ|investing|investor|^invest|rothira|^etfs?$|^fire$|fatfire|^stocks|_stock$|stockinvest|crypto|bitcoin|wealth|retire|dividend|^tax|moneyguy|savingmoney|moneyadvice)' then 'Finance'
        when sub ~ '(teach|^school|schoolcounseling|schoolpsychology|college$|^college|student|education|elearning|university|academ|gradschool|homeschool|medschool|lawschool)' then 'Education'
        else 'Other' end as topic
  from c
),
bt as (select topic, client_id, count(*) n from t group by 1, 2),
g as (select topic, count(*) brands, max(n) top_n, sum(n) n from bt group by topic),
ok as (select topic from g where topic <> 'Other' and brands >= 5 and top_n <= 0.5 * n),
r as (
  select case when t.topic in (select topic from ok) then t.topic else 'All other subreddits' end grp, t.*
  from t
),
a as (
  select grp, count(*) n, count(distinct sub) subs, count(distinct client_id) brands,
    count(*) filter (where not sep) n_b, sum(removed) filter (where not sep) r_b,
    count(*) filter (where sep) n_s, sum(removed) filter (where sep) r_s
  from r group by grp
)
select grp as subreddit_group, subs as subreddits, brands,
  n_b as "comments_16_Jul_to_31_Aug", round(100.0 * r_b / n_b, 1) as "removed_16_Jul_to_31_Aug_pct",
  n_s as "comments_1_to_22_Sep", round(100.0 * r_s / n_s, 1) as "removed_1_to_22_Sep_pct"
from a order by (grp = 'All other subreddits'), "removed_16_Jul_to_31_Aug_pct";

-- @csv topics-intervals.csv
-- The same groups with 95% Wilson intervals for each rate.
with c as (
  select lower(p.subreddit) sub, p.client_id, (p.posted_date >= '2026-09-01') sep,
    case when p.late_removal_detected_at is not null or p.status = 'removed' then 1 else 0 end removed
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-22'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
),
t as (
  select c.*,
    case
        when sub ~ '(legal|lawyer|attorney|lawsuit|lawfirm|^law$|lawschool|personalinjury|divorce|immigration|custody)' then 'Legal'
        when sub ~ '(^ai_|_ai$|^ai$|^ai(tools|writing|assisted|tubers|gamedev|jailbreak|agents|video|search|coding)|^llm|llm$|llmdevs|localllm|gpt|chatbot|artificial|machinelearning|writingwithai|agentic)' then 'AI tools'
        when sub ~ '(saas|startup|entrepreneur|smallbusiness|b2b|^sales|_sales|salesforce|salestechniques|salesoperations|salesengineers|marketing|^crm|gtm|founder|growthhack|analytics|nocode|^automation$|coldemail|leadgen|^seo|seo$|agency|business|ecommerce|dropship|buildinpublic)' then 'SaaS and B2B'
        when sub ~ '(glp|semaglutide|tirzepatide|retatrutide|mounjaro|wegovy|ozempic|zepbound|weightloss|bariatric|gastricbypass)' then 'GLP-1 and weight loss'
        when sub ~ '(supplement|noot|vitamin|biohack|peptide|longevity|herbalism|nutraceutical)' then 'Supplements'
        when sub ~ '(fitness|running|^runners|runners$|marathon|crossfit|gym|weightlifting|weighttraining|kettlebell|bodyweight|triathlon|athlete|workout|climbharder)' then 'Fitness'
        when sub ~ '(travel|flight|airline|airways|^cruises?$|cruisefans|cruises$|honeymoon|^visiting|backpacking)' then 'Travel'
        when sub ~ '(financ|investing|investor|^invest|rothira|^etfs?$|^fire$|fatfire|^stocks|_stock$|stockinvest|crypto|bitcoin|wealth|retire|dividend|^tax|moneyguy|savingmoney|moneyadvice)' then 'Finance'
        when sub ~ '(teach|^school|schoolcounseling|schoolpsychology|college$|^college|student|education|elearning|university|academ|gradschool|homeschool|medschool|lawschool)' then 'Education'
        else 'Other' end as topic
  from c
),
bt as (select topic, client_id, count(*) n from t group by 1, 2),
g as (select topic, count(*) brands, max(n) top_n, sum(n) n from bt group by topic),
ok as (select topic from g where topic <> 'Other' and brands >= 5 and top_n <= 0.5 * n),
r as (
  select case when t.topic in (select topic from ok) then t.topic else 'All other subreddits' end grp, t.*
  from t
),
a as (
  select grp, count(*) n, count(distinct sub) subs, count(distinct client_id) brands,
    count(*) filter (where not sep) n_b, sum(removed) filter (where not sep) r_b,
    count(*) filter (where sep) n_s, sum(removed) filter (where sep) r_s
  from r group by grp
)
select grp as subreddit_group,
  round(100.0 * r_b / n_b, 1) as "removed_16_Jul_to_31_Aug_pct",
  round(100.0 * ((r_b::numeric / n_b + 1.92 / n_b) - 1.96 * sqrt((r_b::numeric / n_b) * (1 - r_b::numeric / n_b) / n_b + 0.9604 / (n_b * n_b))) / (1 + 3.8416 / n_b), 1) as "interval_low_16_Jul_to_31_Aug_pct",
  round(100.0 * ((r_b::numeric / n_b + 1.92 / n_b) + 1.96 * sqrt((r_b::numeric / n_b) * (1 - r_b::numeric / n_b) / n_b + 0.9604 / (n_b * n_b))) / (1 + 3.8416 / n_b), 1) as "interval_high_16_Jul_to_31_Aug_pct",
  round(100.0 * r_s / n_s, 1) as "removed_1_to_22_Sep_pct",
  round(100.0 * ((r_s::numeric / n_s + 1.92 / n_s) - 1.96 * sqrt((r_s::numeric / n_s) * (1 - r_s::numeric / n_s) / n_s + 0.9604 / (n_s * n_s))) / (1 + 3.8416 / n_s), 1) as "interval_low_1_to_22_Sep_pct",
  round(100.0 * ((r_s::numeric / n_s + 1.92 / n_s) + 1.96 * sqrt((r_s::numeric / n_s) * (1 - r_s::numeric / n_s) / n_s + 0.9604 / (n_s * n_s))) / (1 + 3.8416 / n_s), 1) as "interval_high_1_to_22_Sep_pct"
from a order by (grp = 'All other subreddits'), "removed_16_Jul_to_31_Aug_pct";

-- @csv topics-excluded.csv
-- Groups defined in topics.csv but not reported, and why.
with c as (
  select lower(p.subreddit) sub, p.client_id
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-22'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
),
t as (select c.*,
    case
        when sub ~ '(legal|lawyer|attorney|lawsuit|lawfirm|^law$|lawschool|personalinjury|divorce|immigration|custody)' then 'Legal'
        when sub ~ '(^ai_|_ai$|^ai$|^ai(tools|writing|assisted|tubers|gamedev|jailbreak|agents|video|search|coding)|^llm|llm$|llmdevs|localllm|gpt|chatbot|artificial|machinelearning|writingwithai|agentic)' then 'AI tools'
        when sub ~ '(saas|startup|entrepreneur|smallbusiness|b2b|^sales|_sales|salesforce|salestechniques|salesoperations|salesengineers|marketing|^crm|gtm|founder|growthhack|analytics|nocode|^automation$|coldemail|leadgen|^seo|seo$|agency|business|ecommerce|dropship|buildinpublic)' then 'SaaS and B2B'
        when sub ~ '(glp|semaglutide|tirzepatide|retatrutide|mounjaro|wegovy|ozempic|zepbound|weightloss|bariatric|gastricbypass)' then 'GLP-1 and weight loss'
        when sub ~ '(supplement|noot|vitamin|biohack|peptide|longevity|herbalism|nutraceutical)' then 'Supplements'
        when sub ~ '(fitness|running|^runners|runners$|marathon|crossfit|gym|weightlifting|weighttraining|kettlebell|bodyweight|triathlon|athlete|workout|climbharder)' then 'Fitness'
        when sub ~ '(travel|flight|airline|airways|^cruises?$|cruisefans|cruises$|honeymoon|^visiting|backpacking)' then 'Travel'
        when sub ~ '(financ|investing|investor|^invest|rothira|^etfs?$|^fire$|fatfire|^stocks|_stock$|stockinvest|crypto|bitcoin|wealth|retire|dividend|^tax|moneyguy|savingmoney|moneyadvice)' then 'Finance'
        when sub ~ '(teach|^school|schoolcounseling|schoolpsychology|college$|^college|student|education|elearning|university|academ|gradschool|homeschool|medschool|lawschool)' then 'Education'
        else 'Other' end as topic
  from c),
bt as (select topic, client_id, count(*) n from t group by 1, 2),
g as (select topic, count(*) brands, max(n) top_n, sum(n) n from bt group by topic)
select topic as subreddit_group, n as comments, brands, round(100.0 * top_n / n, 1) as largest_brand_share_pct,
  case when brands < 5 then 'fewer than 5 brands' else 'one brand has more than half the comments' end as reason_not_reported
from g where topic <> 'Other' and not (brands >= 5 and top_n <= 0.5 * n) order by n desc;

-- @csv breadth.csv
-- How widely the September rise spread. Subreddits with 5 or more comments, and brands with 20 or more,
-- both from 16 July to 31 August and from 1 to 22 September: how many removed a larger share in September.
with c as (
  select lower(p.subreddit) sub, p.client_id, (p.posted_date >= '2026-09-01') sep,
    case when p.late_removal_detected_at is not null or p.status = 'removed' then 1 else 0 end removed
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-22'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
),
s as (select sub unit, count(*) filter (where not sep) n_b, avg(removed) filter (where not sep) r_b,
             count(*) filter (where sep) n_s, avg(removed) filter (where sep) r_s from c group by sub),
b as (select client_id::text unit, count(*) filter (where not sep) n_b, avg(removed) filter (where not sep) r_b,
             count(*) filter (where sep) n_s, avg(removed) filter (where sep) r_s from c group by client_id),
u as (
  select 'Subreddits (5+ comments in each period)' as compared, * from s where n_b >= 5 and n_s >= 5
  union all
  select 'Brands (20+ comments in each period)', * from b where n_b >= 20 and n_s >= 20
)
select compared, count(*) as units,
  count(*) filter (where r_s > r_b) as "removed_more_in_September",
  count(*) filter (where r_s <= r_b) as removed_same_or_less,
  round(100 * percentile_cont(0.5) within group (order by r_b)::numeric, 1) as "median_removed_16_Jul_to_31_Aug_pct",
  round(100 * percentile_cont(0.5) within group (order by r_s)::numeric, 1) as "median_removed_1_to_22_Sep_pct"
from u group by compared order by compared desc;

-- @csv accounts.csv
-- The posting account is recorded only for comments that passed the same-day check (read from the live comment),
-- so this compares, per account, the share of its passing comments removed later. Accounts with 5 or more passing
-- comments both from 16 July to 31 August and from 1 to 22 September. Account names are never exported.
with c as (
  select lower(p.worker_reddit_author) acct, (p.posted_date >= '2026-09-01') sep,
    case when p.late_removal_detected_at is not null then 1 else 0 end removed_later
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-22'
    and p.status = 'verified' and p.worker_comment_url is not null and p.worker_reddit_author is not null
),
a as (select acct, count(*) filter (where not sep) n_b, avg(removed_later) filter (where not sep) r_b,
             count(*) filter (where sep) n_s, avg(removed_later) filter (where sep) r_s from c group by acct)
select 'Posting accounts (5+ passing comments in each period)' as compared, count(*) as units,
  count(*) filter (where r_s > r_b) as "more_removed_later_in_September",
  count(*) filter (where r_s <= r_b) as same_or_fewer,
  round(100 * percentile_cont(0.5) within group (order by r_b)::numeric, 1) as "median_removed_later_16_Jul_to_31_Aug_pct",
  round(100 * percentile_cont(0.5) within group (order by r_s)::numeric, 1) as "median_removed_later_1_to_22_Sep_pct",
  (select count(*) from posted_comments p where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-22'
     and p.status = 'verified' and p.worker_comment_url is not null) as passing_comments,
  (select count(*) from c) as passing_comments_with_author
from a where n_b >= 5 and n_s >= 5;

-- @csv first-check-timing.csv
-- Hours from assignment release (created_at) to the same-day check, for comments matched to a check run.
with fc as (
  select s.posted_comment_id::uuid id, min(s.created_at) t
  from sheet_verification_rows s join sheet_verification_runs r on r.id = s.run_id
  where r.target_date between '2026-07-14' and '2026-09-24' and s.row_kind = 'sheet_row'
    and s.posted_comment_id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and (s.verification_result in ('verified','removed') or s.verification_result like 'verified%')
  group by 1
),
h as (
  select extract(epoch from fc.t - p.created_at) / 3600 as hours,
    (fc.t at time zone 'America/New_York')::date = p.posted_date as same_day
  from posted_comments p join fc on fc.id = p.id
  where p.channel = 'reddit' and p.posted_date between '2026-07-16' and '2026-09-22'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
)
select count(*) as comments_matched_to_same_day_check,
  round(100.0 * count(*) filter (where same_day) / count(*), 1) as checked_on_posting_day_pct,
  round(percentile_cont(0.1) within group (order by hours)::numeric, 1) as p10_hours,
  round(percentile_cont(0.5) within group (order by hours)::numeric, 1) as median_hours,
  round(percentile_cont(0.9) within group (order by hours)::numeric, 1) as p90_hours
from h;

-- @csv recheck-coverage.csv
-- Why the window runs 16 July to 22 September: for each week of posting (Thursday to Wednesday, 25 June to
-- 28 September), the share of comments still up after the same-day check whose last re-check came on the
-- sixth night after posting. Weeks before July have no nightly re-checks; the last weeks have not had six nights yet.
with c as (
  select p.posted_date, p.status, p.late_removal_detected_at,
    (p.last_verification_attempt_at at time zone 'America/New_York')::date - p.posted_date as last_k
  from posted_comments p
  where p.channel = 'reddit' and p.posted_date between '2026-06-25' and '2026-09-28'
    and p.status in ('verified','removed') and p.worker_comment_url is not null
)
select (date '2026-06-25' + 7 * ((posted_date - date '2026-06-25') / 7))::text as week_starting,
  count(*) as comments,
  count(*) filter (where status = 'verified' and late_removal_detected_at is null) as still_up_at_last_check,
  round(100.0 * count(*) filter (where status = 'verified' and late_removal_detected_at is null and last_k >= 6)
    / nullif(count(*) filter (where status = 'verified' and late_removal_detected_at is null), 0), 1) as reached_night_6_pct,
  count(*) filter (where late_removal_detected_at is not null) as removed_at_a_nightly_recheck
from c group by 1 order by 1;

-- removal-labels.csv, snapshot-vs-tracking.csv and snapshot-coverage.csv (not SQL)
-- Source: the service's own snapshot of 1,210 of these comments, posted 26 August to 6 September 2026, fetched from
-- Reddit's API on 7 September 2026 at 21:52 UTC with the label each one showed. It covers placements with a full
-- comment link from the service's main contractor team (share links were not fetched; snapshot-coverage.csv).
-- removal-labels.csv counts the labels in that file, per posting cohort:
--   still_up                     the API returned the comment with its text
--   no_longer_up                 comments_fetched - still_up
--   shown_as_removed             body "[removed]" (removal by moderators, AutoModerator or Reddit's spam filters)
--   shown_as_removed_by_Reddit   body "[ Removed by Reddit ]"
--   shown_as_deleted             body "[deleted]"
--   not_returned                 the API returned nothing for the ID
--   share_of_not_up_with_Reddit_label_pct = shown_as_removed_by_Reddit / no_longer_up
-- snapshot-vs-tracking.csv joins the same comments by ID to the delivery records read on 29 September 2026
-- (select id, posted_date, status, late_removal_detected_at, worker_comment_url, channel from posted_comments
-- where id in (<the 1,210 snapshot IDs>)) and applies this report's sample rules and outcomes:
--   in_this_sample, removed_within_a_week_tracked, still_up_after_a_week_tracked,
--   of_those_gone_on_7_Sep = still up after the tracked week but not live in the snapshot
