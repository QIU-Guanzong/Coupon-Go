"""Add mall_items, mall_orders, stamp_campaigns, user_stamp_cards, stamp_events."""
import sqlalchemy as sa
from alembic import op

revision = "0034_stamps_and_qpoint_mall"
down_revision = "0033_coupon_gifts"
branch_labels = None
depends_on = None


def upgrade():
    bind = op.get_bind()
    inspector = sa.inspect(bind)

    if not inspector.has_table("mall_items"):
        op.create_table(
            "mall_items",
            sa.Column("id", sa.Integer(), primary_key=True),
            sa.Column("title", sa.String(120), nullable=False),
            sa.Column("title_en", sa.String(120), nullable=False, server_default=""),
            sa.Column("subtitle", sa.String(160), nullable=False, server_default=""),
            sa.Column("category", sa.String(30), nullable=False, server_default="food"),
            sa.Column("points_cost", sa.Integer(), nullable=False),
            sa.Column("stock_total", sa.Integer(), nullable=False, server_default="100"),
            sa.Column("stock_left", sa.Integer(), nullable=False, server_default="100"),
            sa.Column("badge", sa.String(30), nullable=False, server_default=""),
            sa.Column("image", sa.String(300), nullable=False, server_default=""),
            sa.Column("is_featured", sa.Boolean(), nullable=False, server_default=sa.false()),
            sa.Column("status", sa.String(20), nullable=False, server_default="active"),
            sa.Column("valid_to", sa.DateTime(), nullable=True),
            sa.Column("created_at", sa.DateTime(), nullable=False),
            sa.CheckConstraint("points_cost > 0", name="ck_mall_items_cost_pos"),
            sa.CheckConstraint("stock_left >= 0", name="ck_mall_items_stock_nonneg"),
        )

    if not inspector.has_table("mall_orders"):
        op.create_table(
            "mall_orders",
            sa.Column("id", sa.Integer(), primary_key=True),
            sa.Column("user_id", sa.Integer(), sa.ForeignKey("users.id"), nullable=False),
            sa.Column("item_id", sa.Integer(), sa.ForeignKey("mall_items.id"), nullable=False),
            sa.Column("points_spent", sa.Integer(), nullable=False),
            sa.Column("status", sa.String(20), nullable=False, server_default="redeemed"),
            sa.Column("redemption_code", sa.String(64), nullable=False, unique=True),
            sa.Column("created_at", sa.DateTime(), nullable=False),
        )
        op.create_index("ix_mall_orders_user_id", "mall_orders", ["user_id"])

    if not inspector.has_table("stamp_campaigns"):
        op.create_table(
            "stamp_campaigns",
            sa.Column("id", sa.Integer(), primary_key=True),
            sa.Column("shop_id", sa.Integer(), sa.ForeignKey("shops.id"), nullable=False),
            sa.Column("title", sa.String(120), nullable=False),
            sa.Column("rule_text", sa.String(200), nullable=False),
            sa.Column("target_stamps", sa.Integer(), nullable=False, server_default="5"),
            sa.Column("reward_title", sa.String(120), nullable=False),
            sa.Column("reward_coupon_id", sa.Integer(), sa.ForeignKey("coupons.id"), nullable=True),
            sa.Column("cover_image", sa.String(300), nullable=False, server_default=""),
            sa.Column("valid_to", sa.DateTime(), nullable=False),
            sa.Column("status", sa.String(20), nullable=False, server_default="active"),
            sa.Column("created_at", sa.DateTime(), nullable=False),
            sa.CheckConstraint("target_stamps > 0", name="ck_stamp_campaigns_target_pos"),
        )
        op.create_index("ix_stamp_campaigns_shop_id", "stamp_campaigns", ["shop_id"])

    if not inspector.has_table("user_stamp_cards"):
        op.create_table(
            "user_stamp_cards",
            sa.Column("id", sa.Integer(), primary_key=True),
            sa.Column("user_id", sa.Integer(), sa.ForeignKey("users.id"), nullable=False),
            sa.Column("campaign_id", sa.Integer(), sa.ForeignKey("stamp_campaigns.id"), nullable=False),
            sa.Column("stamps_collected", sa.Integer(), nullable=False, server_default="0"),
            sa.Column("status", sa.String(20), nullable=False, server_default="in_progress"),
            sa.Column("reward_wallet_item_id", sa.Integer(), sa.ForeignKey("wallet_items.id"), nullable=True),
            sa.Column("updated_at", sa.DateTime(), nullable=False),
            sa.Column("created_at", sa.DateTime(), nullable=False),
            sa.UniqueConstraint("user_id", "campaign_id", name="uq_user_stamp_card"),
            sa.CheckConstraint("stamps_collected >= 0", name="ck_user_stamp_nonneg"),
        )
        op.create_index("ix_user_stamp_cards_user_id", "user_stamp_cards", ["user_id"])

    if not inspector.has_table("stamp_events"):
        op.create_table(
            "stamp_events",
            sa.Column("id", sa.Integer(), primary_key=True),
            sa.Column("card_id", sa.Integer(), sa.ForeignKey("user_stamp_cards.id"), nullable=False),
            sa.Column("delta", sa.Integer(), nullable=False, server_default="1"),
            sa.Column("note", sa.String(200), nullable=False, server_default=""),
            sa.Column("created_at", sa.DateTime(), nullable=False),
        )
        op.create_index("ix_stamp_events_card_id", "stamp_events", ["card_id"])


def downgrade():
    op.drop_table("stamp_events")
    op.drop_table("user_stamp_cards")
    op.drop_table("stamp_campaigns")
    op.drop_table("mall_orders")
    op.drop_table("mall_items")
