// SPDX-License-Identifier: GPL-2.0-only
#include "awdl_policy.h"
#include "pipe_server.h"
#include "proxy.h"
#include "radio_link.h"

#undef NDEBUG
#include <atomic>
#include <cassert>
#include <cstdio>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

namespace {

void test_radio_link_abi() {
  static_assert(RADIO_LINK_VERSION == 3u);
  static_assert(sizeof(radio_link_header) == 8u);
  static_assert(sizeof(radio_link_hello) == 8u);
}

void test_regproxy_defaults() {
  RegProxy proxy;
  assert(!proxy.is_open());
  assert(!proxy.failed());
  assert(proxy.vendor() == 0);
  assert(proxy.device() == 0);
  assert(proxy.subsystem() == 0);
  assert(proxy.bar_len() == 0);
  assert(proxy.read32(0) == 0xFFFFFFFFu);
  std::vector<RegOp> ops{{0, 0, 0}};
  assert(!proxy.batch(ops));
  assert(!proxy.set_close_ops(ops));
}

void test_pipe_server_options_and_framing() {
  const std::string pipe_name =
      "\\\\.\\pipe\\nekodrop-radio-common-test-" + std::to_string(GetCurrentProcessId());
  std::atomic<bool> stop{false};
  PipeServer server(pipe_name, [&] { return stop.load(); },
                    {.buffer_bytes = 1u << 19, .enable_shm = false, .restrict_dacl = false});
  assert(server.valid());
  assert(!server.shm_active());
  assert(server.shm_cap_flag() == 0);

  std::vector<uint8_t> client_rx;
  bool client_ok = false;
  std::thread client([&] {
    HANDLE h = CreateFileA(pipe_name.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr,
                           OPEN_EXISTING, 0, nullptr);
    if (h == INVALID_HANDLE_VALUE) {
      stop = true;
      return;
    }

    radio_link_header hdr{};
    DWORD got = 0;
    if (!ReadFile(h, &hdr, sizeof(hdr), &got, nullptr) || got != sizeof(hdr) ||
        hdr.type != RADIO_LINK_HELLO || hdr.length != sizeof(radio_link_hello)) {
      CloseHandle(h);
      stop = true;
      return;
    }
    radio_link_hello hello{};
    if (!ReadFile(h, &hello, sizeof(hello), &got, nullptr) || got != sizeof(hello) ||
        hello.version != RADIO_LINK_VERSION || hello.channel != 149 || hello.width_mhz != 80) {
      CloseHandle(h);
      stop = true;
      return;
    }

    if (!ReadFile(h, &hdr, sizeof(hdr), &got, nullptr) || got != sizeof(hdr) ||
        hdr.type != RADIO_LINK_RX || hdr.length != 3u) {
      CloseHandle(h);
      stop = true;
      return;
    }
    client_rx.resize(hdr.length);
    if (!ReadFile(h, client_rx.data(), hdr.length, &got, nullptr) || got != hdr.length) {
      CloseHandle(h);
      stop = true;
      return;
    }

    const radio_link_header tx_hdr{RADIO_LINK_SET_CHANNEL, 0, 1u};
    const uint8_t ch = 44;
    DWORD put = 0;
    client_ok = WriteFile(h, &tx_hdr, sizeof(tx_hdr), &put, nullptr) && put == sizeof(tx_hdr) &&
                WriteFile(h, &ch, 1, &put, nullptr) && put == 1;
    CloseHandle(h);
  });

  assert(server.wait_for_client());
  assert(server.connected());

  const radio_link_hello hello{RADIO_LINK_VERSION, 149, 80, {server.shm_cap_flag(), 0}};
  assert(server.send(RADIO_LINK_HELLO,
                     {reinterpret_cast<const uint8_t *>(&hello), sizeof(hello)}));

  const radio_link_header raw_hdr{RADIO_LINK_RX, 0, 3u};
  std::vector<uint8_t> raw(sizeof(raw_hdr) + 3u);
  std::memcpy(raw.data(), &raw_hdr, sizeof(raw_hdr));
  raw[sizeof(raw_hdr) + 0] = 0xaa;
  raw[sizeof(raw_hdr) + 1] = 0xbb;
  raw[sizeof(raw_hdr) + 2] = 0xcc;
  assert(server.send_raw(raw));

  radio_link_header in_hdr{};
  uint8_t in_ch = 0;
  assert(server.read_exact(&in_hdr, sizeof(in_hdr)));
  assert(in_hdr.type == RADIO_LINK_SET_CHANNEL && in_hdr.length == 1u);
  assert(server.read_exact(&in_ch, 1));
  assert(in_ch == 44);

  client.join();
  server.drop_client();
  assert(client_ok);
  assert((client_rx == std::vector<uint8_t>{0xaa, 0xbb, 0xcc}));

  /* Also verify SHM-enabled PipeServer initializes and reports capability. */
  PipeServer shm_server(pipe_name + "-shm", [] { return false; },
                        {.enable_shm = true, .restrict_dacl = false});
  assert(shm_server.valid());
  assert(shm_server.shm_active());
  assert(shm_server.shm_cap_flag() != 0);
}

void test_merged_awdl_policy_contracts() {
  assert(!awdl::ba_tx_session_idle(false, 0, 0, 1000000, 0, 3400000));
  assert(awdl::ba_tx_session_idle(false, 0, 0, 1000000, 0, 3600000));
  assert(awdl::ba_tx_session_idle(false, 0, 0, 1000000, 0, 2600000, 1500000));

  awdl::AddbaRequest req{};
  const uint8_t own[6] = {0x02, 1, 2, 3, 4, 5};
  const uint8_t peer[6] = {0x02, 6, 7, 8, 9, 10};
  uint8_t frame[awdl::kAddbaResponseLength] = {};
  frame[0] = 0xd0;
  std::memcpy(frame + 4, own, 6);
  std::memcpy(frame + 10, peer, 6);
  frame[24] = 3;
  frame[25] = 0;
  frame[26] = 5;
  const uint16_t params = uint16_t(1u | 2u | (0u << 2) | (64u << 6));
  frame[27] = static_cast<uint8_t>(params & 0xffu);
  frame[28] = static_cast<uint8_t>(params >> 8);
  assert(awdl::parse_addba_request(frame, sizeof(frame), own, &req));
  assert(req.amsdu && req.immediate && req.window == 64 && req.token == 5);

  uint8_t rsp[awdl::kAddbaResponseLength] = {};
  awdl::build_addba_response(rsp, req, own, 1, false, awdl::kAddbaDeclined);
  assert(rsp[27] == awdl::kAddbaDeclined && rsp[28] == 0);
}

} // namespace

int main() {
  test_radio_link_abi();
  test_regproxy_defaults();
  test_pipe_server_options_and_framing();
  test_merged_awdl_policy_contracts();
  std::printf("PASS: radio_common tests succeeded\n");
  return 0;
}
