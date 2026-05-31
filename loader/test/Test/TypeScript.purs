module Test.TypeScript (typecheckRoutes) where

import Prelude

import Data.Foldable (for_)
import Data.String as String
import Data.Tuple.Nested (type (/\), (/\))
import Effect.Aff (Aff, bracket)
import Effect.Class (liftEffect)
import Loader.Main (mkdirSync, writeFileSync)
import Node.Buffer as Buffer
import Node.ChildProcess as Process
import Node.ChildProcess.Types (Exit(..))
import Node.Encoding (Encoding(..))
import Node.FS.Sync as FS
import Test.Spec.Assertions (fail)

-- Exercise the emitted modules as a TypeScript consumer, rather than pinning
-- comments and formatting while accepting code that does not typecheck.
typecheckRoutes :: Boolean -> Array (String /\ String) -> Array (String /\ String) -> Aff Unit
typecheckRoutes strict routes middleware = bracket
  (liftEffect $ FS.mkdtemp "loader/test/.typecheck-")
  (\dir -> liftEffect $ FS.rm' dir { recursive: true, force: true, maxRetries: 0, retryDelay: 0 })
  \dir -> do
    liftEffect do
      mkdirSync (dir <> "/app")
      for_ modules \name -> do
        let path = dir <> "/output/" <> name
        mkdirSync path
        writeFileSync (path <> "/index.js") compiledModule
      for_ routes \(name /\ source) ->
        writeFileSync (dir <> "/app/" <> name <> ".tsx") source
      for_ middleware \(name /\ source) ->
        writeFileSync (dir <> "/" <> name <> ".ts") source
      writeFileSync (dir <> "/consumer.tsx") $ String.joinWith "\n"
        ( [ "import type { ReactNode } from 'react';" ] <> map consumer routes <>
            [ "import { middleware, config } from './middleware';"
            , "import { middleware as withoutConfig } from './middleware-no-config';"
            , "void middleware; void config; void withoutConfig;"
            , "import { generateMetadata } from './app/server-page-metadata';"
            , "import { generateViewport } from './app/server-page-viewport';"
            , "import { generateStaticParams } from './app/static-params-page';"
            , "import { dynamic, revalidate } from './app/page-with-config';"
            , "void generateMetadata; void generateViewport; void generateStaticParams;"
            , "void dynamic; void revalidate;"
            ]
        )
      writeFileSync (dir <> "/tsconfig.json") $
        "{\"compilerOptions\":{\"target\":\"ES2022\",\"module\":\"ESNext\",\"moduleResolution\":\"Bundler\",\"jsx\":\"react-jsx\",\"allowJs\":true,\"checkJs\":false,\"skipLibCheck\":true,\"strict\":" <> show strict <> ",\"noEmit\":true,\"types\":[\"react\",\"node\"]},\"include\":[\"**/*.ts\",\"**/*.tsx\"]}"
    result <- liftEffect $ Process.spawnSync "node_modules/.bin/tsc" [ "--project", dir, "--pretty", "false" ]
    case result.exitStatus of
      Normally 0 -> pure unit
      _ -> do
        stdout <- liftEffect $ Buffer.toString UTF8 result.stdout
        stderr <- liftEffect $ Buffer.toString UTF8 result.stderr
        fail (stdout <> stderr)
  where
  consumer (name /\ _)
    | name == "handler" = "import { GET, POST } from './app/handler'; void GET; void POST;"
    | name == "handler-delete" = "import { DELETE } from './app/handler-delete'; void DELETE;"
    | otherwise =
        let
          binding = "Route_" <> String.replaceAll (String.Pattern "-") (String.Replacement "_") name
        in
          "import " <> binding <> " from './app/" <> name <> "'; const rendered_" <> binding <> ": ReactNode = <" <> binding <> " />;"

  modules =
    [ "Page.Home"
    , "Layout.Root"
    , "ErrorBoundary.Root"
    , "Loading.Root"
    , "NotFound.Root"
    , "Page.Foo"
    , "Page.Blog.Slug"
    , "Template.Dashboard"
    , "GlobalError.Root"
    , "Page.Marketing_.About"
    , "Handler.Api.Hello"
    , "Handler.Api.Item"
    , "Slot.Modal.Page.Root"
    , "Default.Root"
    , "Page.Blog"
    , "Middleware"
    ]

  -- The same unannotated JavaScript ABI emitted by PureScript: async pages,
  -- component-factory error boundaries, and named route/configuration exports.
  compiledModule = String.joinWith "\n"
    [ "import { createElement } from 'react';"
    , "export const page = props => Promise.resolve(createElement('main', props));"
    , "export default page;"
    , "export const layout = page, template = page, loading = page, notFound = page;"
    , "export const error = () => Promise.resolve(props => createElement('main', props));"
    , "export const globalError = error;"
    , "export const metadata = props => Promise.resolve({ title: 'Fixture' });"
    , "export const viewport = props => Promise.resolve({ width: 'device-width' });"
    , "export const staticParams = () => Promise.resolve([]);"
    , "export const get = () => Promise.resolve(new Response('fixture'));"
    , "export const post = get, delete_ = get;"
    , "export const middleware = get;"
    , "export const config = { matcher: ['/fixture'] };"
    , "export const dynamic = 'force-dynamic', revalidate = 60;"
    ]
