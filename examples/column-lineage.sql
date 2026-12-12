SELECT
  o.order_id AS order_id,
  o.amount AS amount,
  c.segment AS customer_segment
FROM raw_orders AS o
INNER JOIN customers AS c
  ON o.customer_id = c.customer_id;
