select cast(order_ts as date) as order_date,
       currency,
       count(*)    as orders,
       sum(amount) as revenue
from {{ ref('stg_orders') }}
group by 1, 2
