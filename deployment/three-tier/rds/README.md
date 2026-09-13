# ShopZy RDS MySQL tier

Use a private Amazon RDS for MySQL instance in the same VPC as the application EC2. Set Public access to No. Permit inbound TCP 3306 only from the app EC2 security group. The app setup script creates `ecommerce_db`, a limited `shopzy_app` user, and imports `db.sql` only when the schema is empty. The app uses TLS with the AWS RDS CA bundle.

The RDS master password is prompted during initial app setup and is not committed. The admin login is a ShopZy account in the `users` table, separate from the RDS master account.
