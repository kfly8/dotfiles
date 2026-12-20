use v5.44;
use utf8;
use FindBin;
use lib "$FindBin::RealBin/../lib";
BEGIN { $ENV{PERL_CARMEL_PATH} = "$FindBin::RealBin/.." }    # agents/, where carmel install ran
use Carmel::Setup;
use Test2::V0;
use AgentTools qw(run_status);
use File::Temp qw(tempdir);
use Path::Tiny qw(path);

my $tool = path("$FindBin::RealBin/../bin/routes")->realpath;

# A throwaway app: two file routes, one code route file with a literal, a
# parameter and a computed path, and a mount that cannot be read.
my $repo = path(tempdir(CLEANUP => 1))->realpath;
sub put ($file, $text) { $repo->child($file)->touchpath->spew_utf8($text) }

put('src/app/route-table.gen.ts', <<~'TS');
  import r0 from '../routes/x/new.get'
  import r1 from '../routes/x/[id]/go.post'

  export type RouteKey = 'GET /x/new' | 'POST /x/:id/go'

  export const fileRoutes = [
    { method: 'GET', path: '/x/new', handler: r0 },
    { method: 'POST', path: '/x/:id/go', handler: r1 },
  ] as const
  TS
put('src/routes/x/new.get.ts', "import { defineHandler } from '../../app/h'\n\nexport default defineHandler((c) => c.text('new'))\n");
put('src/routes/x/[id]/go.post.ts', "export default 1\n");
put('src/app/routes.tsx', <<~'TS');
  import { aForms } from '../a/routes'
  import { lostRoutes } from '../lost/routes'

  app.get('/robots.txt', defineHandler(robots))
  app.route('/a', aForms)
  app.route('/lost', lostRoutes)
  TS
put('src/lost/routes.ts', "export const lostRoutes = make()\n");
put('src/a/routes.ts', <<~'TS');
  export const aForms = new Hono()

  aForms.get('/one', defineHandler(one))

  aForms.post(
    '/:id/go',
    defineHandler(go),
  )

  for (const kind of kinds) aForms.get(pathOf(kind), defineHandler(page))
  TS
put('src/ui/c.tsx', "export function Menu() {\n  const href = routeOf('GET /x/new', { query: { a: '1' } })\n  return href\n}\nconst old = '/a/one'\n");
put('src/ui/c.test.tsx', "routeOf('GET /x/new')\n");

sub routes (@args) {
  chdir $repo or die $!;
  my ($code, $out, $err) = run_status($^X, $tool, @args);
  return ($code, $out, $err);
}

subtest 'without arguments it counts the routes per prefix and names what it could not read' => sub {
  my ($code, $out) = routes();
  is $code, 0;
  like $out, qr{^/x\s+2\s+src/routes/x/ \(files\)$}m, 'file routes are grouped by their first segment';
  like $out, qr{^/a\s+3\s+src/a/routes\.ts$}m, 'code routes are grouped by their mount';
  like $out, qr{^/\s+1\s+src/app/routes\.tsx$}m, 'a route registered in routes.tsx has no mount';
  like $out, qr{/lost\s+lostRoutes\s+src/lost/routes\.ts}, 'a mount without readable registrations is named';
  like $out, qr/^6 routes \(2 from files, 4 from code\)/m, 'the total says where the routes come from';
};

subtest 'words narrow the list; the line of a code route is the registration' => sub {
  my ($code, $out) = routes('go');
  is $code, 0;
  like $out, qr{^POST\s+/a/:id/go\s+src/a/routes\.ts:5\s+\[code\]$}m, 'a registration split over lines';
  like $out, qr{^POST\s+/x/:id/go\s+src/routes/x/\[id\]/go\.post\.ts:1\s+\[file\]$}m, 'a file route';
  my (undef, $none) = routes('nothing-like-this');
  like $none, qr/No route matches/;
  my ($c, $computed) = routes('pathOf');
  like $computed, qr{<pathOf\(kind\)>}, 'a computed path is shown as the expression';
};

subtest '--uses finds routeOf() calls and written paths, and counts the tests apart' => sub {
  my ($code, $out) = routes('--uses', 'GET /x/new');
  is $code, 0;
  like $out, qr{routeOf\(\) calls:\n\s+src/ui/c\.tsx\n\s+2: .*routeOf\('GET /x/new'.*  <- Menu$}m, 'the call, and the component it is in';
  like $out, qr{^Tests: 1 files\n\s+src/ui/c\.test\.tsx}m, 'tests are listed apart';
  my (undef, $written) = routes('--uses', '/a/one');
  like $written, qr{Paths written out:\n\s+src/ui/c\.tsx\n\s+5: .*'/a/one'}, 'a path written out';
  my ($bad) = routes('--uses', 'no-slash');
  isnt $bad, 0, 'something that is not a route is refused';
};

subtest '--open prints the handler' => sub {
  my ($code, $out) = routes('--open', 'GET /x/new');
  is $code, 0;
  like $out, qr{^3\texport default defineHandler}m, 'a file route prints its file with line numbers';
  my ($c, $none, $err) = routes('--open', 'GET /nope');
  isnt $c, 0, 'an unknown route fails';
  like $err, qr/no route 'GET \/nope'/;
};

done_testing;
