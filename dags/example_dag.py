"""Example DAG for Airflow 3 on EKS tutorial."""

from __future__ import annotations

import datetime

from airflow.decorators import dag, task


@dag(
    dag_id="example_eks_tutorial",
    start_date=datetime.datetime(2025, 1, 1, tzinfo=datetime.timezone.utc),
    schedule="@daily",
    catchup=False,
    tags=["tutorial", "eks"],
    doc_md="""
    Minimal DAG to validate local Docker Compose and EKS deployments.
    """,
)
def example_eks_tutorial():
    @task
    def hello() -> str:
        return "Hello from Airflow 3 on EKS!"

    @task
    def echo(message: str) -> None:
        print(message)

    echo(hello())


example_eks_tutorial()
