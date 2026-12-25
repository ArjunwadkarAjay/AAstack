defmodule Shop do
  alias Shop.{Cart}
  import Shop.Pricing, only: [with_tax: 1]

  def checkout(cart) do
    cart |> Shop.Cart.total() |> with_tax()
  end
end
