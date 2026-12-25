module Web.View.Layout (defaultLayout, Html) where

import IHP.ViewPrelude
import IHP.Environment
import Generated.Types
import Web.Types
import Web.Routes
import Application.Helper.View

defaultLayout :: Html -> Html
defaultLayout inner = [hsx|
<!DOCTYPE html>
<html lang="en">
    <head>
        <meta charset="utf-8"/>
        <meta name="viewport" content="width=device-width, initial-scale=1, shrink-to-fit=no"/>
        <title>Wanaka Security</title>
        <link rel="stylesheet" href={assetPath "/app.css"}/>
    </head>
    <body>
        <main class="container mt-4">
            {inner}
        </main>
    </body>
</html>
|]
