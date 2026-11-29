# Provisions administrative, migration, and query-only permission roles.
"""Create database roles for the selected environment.

Revision ID: 0003
Revises: 0002
"""

import os

from alembic import op

revision: str = "0003"
down_revision: str | None = "0002"
branch_labels: str | None = None
depends_on: str | None = None


# Creates non-login roles and transfers application ownership to the migrator.
def upgrade() -> None:
    """Provision one environment without granting runtime administrative access."""
    environment = os.environ.get("APP_ENV", "development")
    if environment not in {"development", "production"}:
        raise ValueError("APP_ENV must be development or production")
    suffix = "PROD" if environment == "production" else "DEV"
    prefix = f"yoink_{suffix.lower()}"
    for kind in ("admin", "migrator", "readonly"):
        role = f"{prefix}_{kind}"
        op.execute(
            f"""
            DO $roles$
            BEGIN
                IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '{role}') THEN
                    RAISE EXCEPTION 'Role {role} already exists; review required';
                END IF;
                CREATE ROLE {role} NOLOGIN NOSUPERUSER NOCREATEDB
                    NOCREATEROLE INHERIT NOREPLICATION NOBYPASSRLS;
                EXECUTE format(
                    'GRANT CONNECT ON DATABASE %I TO {role}', current_database()
                );
            END
            $roles$;
            """
        )
    admin = f"{prefix}_admin"
    migrator = f"{prefix}_migrator"
    readonly = f"{prefix}_readonly"
    runtime = f"{prefix}_runtime"
    op.execute(f"GRANT {migrator} TO {admin} WITH ADMIN OPTION")
    op.execute(f"GRANT USAGE, CREATE ON SCHEMA public TO {migrator}")
    op.execute(f"GRANT USAGE, CREATE ON SCHEMA public TO {admin} WITH GRANT OPTION")
    op.execute(f"GRANT USAGE ON SCHEMA public TO {readonly}")
    op.execute(
        f"""
        DO $ownership$
        DECLARE
            item record;
        BEGIN
            EXECUTE format(
                'GRANT {migrator} TO %I WITH INHERIT TRUE, SET TRUE', current_user
            );
            FOR item IN
                SELECT c.relname FROM pg_class c
                JOIN pg_namespace n ON n.oid = c.relnamespace
                WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p')
            LOOP
                EXECUTE format(
                    'ALTER TABLE public.%I OWNER TO {migrator}', item.relname
                );
                IF item.relname <> 'alembic_version' THEN
                    EXECUTE format(
                        'GRANT SELECT ON TABLE public.%I TO {readonly}', item.relname
                    );
                END IF;
            END LOOP;
            FOR item IN
                SELECT c.relname FROM pg_class c
                JOIN pg_namespace n ON n.oid = c.relnamespace
                WHERE n.nspname = 'public' AND c.relkind = 'S'
            LOOP
                EXECUTE format(
                    'ALTER SEQUENCE public.%I OWNER TO {migrator}', item.relname
                );
            END LOOP;
            ALTER DEFAULT PRIVILEGES FOR ROLE {migrator} IN SCHEMA public
                GRANT SELECT, INSERT ON TABLES TO {runtime};
            ALTER DEFAULT PRIVILEGES FOR ROLE {migrator} IN SCHEMA public
                GRANT USAGE ON SEQUENCES TO {runtime};
            ALTER DEFAULT PRIVILEGES FOR ROLE {migrator} IN SCHEMA public
                GRANT SELECT ON TABLES TO {readonly};
        END
        $ownership$;
        """
    )


# Avoids silently deleting shared roles or stranding objects owned by the migrator.
def downgrade() -> None:
    """Require deliberate ownership transfer and role removal by an administrator."""
    raise RuntimeError(
        "Database role migration is irreversible; transfer ownership and remove "
        "the roles explicitly as a database administrator"
    )
