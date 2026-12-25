defmodule Shop.Cart do
  @moduledoc "A shopping cart."
  alias Shop.Pricing
  require Logger

  defstruct items: []

  @doc "Add a SKU."
  def add(%__MODULE__{items: items} = cart, sku) do
    Logger.debug("add #{sku}")
    %{cart | items: [{sku, Pricing.price(sku)} | items]}
  end

  def total(cart), do: cart.items |> Enum.map(&elem(&1, 1)) |> sum()

  def to_json(cart), do: Jason.encode!(cart.items)

  defp sum(xs), do: Enum.sum(xs)

  defmodule Line do
    @moduledoc false
    def new(sku, cents), do: {sku, cents}
  end
end
