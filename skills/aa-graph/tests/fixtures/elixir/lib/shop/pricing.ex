defmodule Shop.Pricing do
  @moduledoc "Prices and taxes."

  @tax_rate 0.2

  @doc "Price of a SKU in cents."
  def price(sku) when is_binary(sku), do: lookup(sku)

  def with_tax(cents), do: round(cents * (1 + @tax_rate))

  defp lookup(_sku), do: 100
end
