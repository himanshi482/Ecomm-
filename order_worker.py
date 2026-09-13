"""Run order progression separately from Gunicorn web workers."""
from app import run_order_progression

if __name__ == "__main__":
    run_order_progression()
