defmodule CrolodexWeb.PageController do
  use CrolodexWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
