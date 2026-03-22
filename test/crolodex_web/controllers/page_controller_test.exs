defmodule CrolodexWeb.PageControllerTest do
  use CrolodexWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    html = html_response(conn, 200)
    assert html =~ "Crolodex"
    assert html =~ "Filesystem-backed Codex session browser"
  end
end
