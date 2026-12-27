///|
fn main {
  let status = @cli.run(@env.args()[1:])
  if status != 0 {
    @env.exit(status)
  }
}
