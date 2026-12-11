maki.setup({
  -- maki.net blocks loopback unless allowed
  net = { allowed_private_hosts = { "127.0.0.1" } },
})

maki.pack.add({ "https://github.com/ZacharyEllison/maki-smart-permissions" })
