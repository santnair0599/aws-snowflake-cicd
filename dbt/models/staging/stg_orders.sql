-- latest version of each order
select order_id, customer_id, order_ts, amount, currency, source_file, loaded_at
from {{ source('raw', 'ORDERS') }}
qualify row_number() over (partition by order_id order by loaded_at desc) = 1
