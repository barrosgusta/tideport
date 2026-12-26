// SPDX-License-Identifier: GPL-2.0-or-later
#include <libtorrent/session.hpp>
#include <libtorrent/create_torrent.hpp>
#include <libtorrent/load_torrent.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/alert_types.hpp>
#include <libtorrent/read_resume_data.hpp>
#include <libtorrent/write_resume_data.hpp>
#include <libtorrent/version.hpp>
#include <filesystem>
#include <ctime>
#include <map>
#include <set>
#include <stdexcept>
#import "TorrentBridge.h"

namespace lt = libtorrent;
namespace flags = lt::torrent_flags;
using TransferHandle = lt::torrent_handle;
using Settings = lt::settings_pack;
using Options = NSDictionary<NSString *, NSNumber *> *;
using namespace std::chrono_literals;

static NSString *text(std::string const& str) {
    return [[NSString alloc] initWithBytes:str.data() length:str.size()
                                 encoding:NSUTF8StringEncoding] ?: @"";
}

static void report(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"io.github.barrosgusta.Tideport.engine"
        code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

// Never unwind a C++ exception across the Swift boundary.
#define TP_CATCH(result) \
    catch (std::exception const& e) { report(error, text(e.what())); return result; } \
    catch (...) { report(error, @"Unexpected libtorrent error."); return result; }

@implementation TPFile
@end
@implementation TPStatus
@end

static NSArray<TPFile *> *list(lt::torrent_info const& info, TransferHandle const *handle = nullptr) {
    auto const& layout = info.layout();
    NSMutableArray *result = [NSMutableArray array];
    std::vector<std::int64_t> completed;
    std::vector<lt::download_priority_t> priorities;
    if (handle) {
        handle->file_progress(completed);
        priorities = handle->get_file_priorities();
    }
    for (auto i : layout.file_range()) {
        if (layout.pad_file_at(i)) continue;
        auto file = [TPFile new];
        file.index = int(i);
        file.path = text(layout.file_path(i));
        file.size = layout.file_size(i);
        file.completed = size_t(int(i)) < completed.size() ? completed[size_t(int(i))] : 0;
        int priority = size_t(int(i)) < priorities.size() ? uint8_t(priorities[size_t(int(i))]) : 4;
        file.priority = priority == 4 ? 1 : priority;
        [result addObject:file];
    }
    return result;
}

@implementation TPSource {
    @public lt::add_torrent_params params;
}
+ (instancetype)parse:(NSData *)data error:(NSError **)error {
    try {
        auto item = [TPSource new];
        item->params = lt::load_torrent_buffer({static_cast<char const*>(data.bytes), ptrdiff_t(data.length)});
        return item;
    } TP_CATCH(nil)
}
+ (instancetype)magnetLink:(NSString *)uri error:(NSError **)error {
    try {
        auto item = [TPSource new];
        item->params = lt::parse_magnet_uri(uri.UTF8String);
        return item;
    } TP_CATCH(nil)
}
- (NSString *)identifier {
    auto hashes = params.ti ? params.ti->info_hashes() : params.info_hashes;
    std::ostringstream stream;
    if (hashes.has_v1()) stream << hashes.v1;
    else stream << hashes.v2;
    return text(stream.str());
}
- (NSString *)name { return text(params.ti ? params.ti->name() : params.name); }
- (NSString *)magnet { return text(lt::make_magnet_uri(params)); }
- (NSArray<TPFile *> *)files { return params.ti ? list(*params.ti) : @[]; }
+ (NSData *)createFile:(NSString *)path format:(NSString *)format trackers:(NSArray<NSString *> *)trackers
    comment:(NSString *)comment privateTorrent:(BOOL)hidden progress:(BOOL (^)(int))progress error:(NSError **)error {
    try {
        lt::create_flags_t options{};
        if ([format isEqual:@"v1"]) options |= lt::create_torrent::v1_only;
        if ([format isEqual:@"v2"]) options |= lt::create_torrent::v2_only;
        auto files = lt::list_files(path.fileSystemRepresentation, [](std::string const& file) {
            return !std::filesystem::is_symlink(file) && std::filesystem::path(file).filename() != ".DS_Store";
        }, options);
        if (files.empty()) throw std::runtime_error("Choose a file or a folder containing files.");
        lt::create_torrent t(std::move(files), 0, options);
        t.set_creator("Tideport");
        t.set_priv(hidden);
        if (comment.length) t.set_comment(comment.UTF8String);
        for (NSString *url in trackers) t.add_tracker(url.UTF8String);
        int last = -1;
        lt::set_piece_hashes(t, path.stringByDeletingLastPathComponent.fileSystemRepresentation,
            [&](lt::piece_index_t i) {
                auto percent = int(100LL * (int(i) + 1) / t.num_pieces());
                if (percent != last && !progress(percent)) throw std::runtime_error("Cancelled");
                last = percent;
            });
        auto bytes = t.generate_buf();
        return [NSData dataWithBytes:bytes.data() length:bytes.size()];
    } TP_CATCH(nil)
}
@end

static Settings configuration(Options opts, bool local, NSString *device, bool blocked) {
    Settings s;
    s.set_str(Settings::user_agent, "Tideport/0.9.0");
    auto port = std::to_string(local ? 0 : opts[@"port"].intValue);
    std::string listen = local ? "127.0.0.1:0" : "0.0.0.0:" + port + ",[::]:" + port;
    std::string outgoing = local ? "127.0.0.1" : "";
    if (device && !blocked) {
        if (local && ![device isEqualToString:@"lo0"])
            throw std::runtime_error("Only loopback is available in local sessions.");
        outgoing = device.UTF8String;
        listen = outgoing + ":" + port;
    }
    // Empty listeners stop UDP, trackers and DHT. Outgoing TCP has a separate switch.
    s.set_str(Settings::listen_interfaces, blocked ? "" : listen);
    s.set_str(Settings::outgoing_interfaces, blocked ? "127.0.0.1" : outgoing);
    s.set_bool(Settings::enable_incoming_tcp, !blocked);
    s.set_bool(Settings::enable_outgoing_tcp, !blocked);
    s.set_bool(Settings::enable_incoming_utp, !blocked);
    s.set_bool(Settings::enable_outgoing_utp, !blocked);
    if (local) s.set_str(Settings::dht_bootstrap_nodes, "");
    s.set_bool(Settings::enable_dht, !local && !blocked && opts[@"dht"].boolValue);
    bool lan = !local && !blocked && !device;
    s.set_bool(Settings::enable_lsd, lan && opts[@"lsd"].boolValue);
    s.set_bool(Settings::enable_upnp, lan && opts[@"upnp"].boolValue);
    s.set_bool(Settings::enable_natpmp, lan && opts[@"upnp"].boolValue);
    s.set_int(Settings::connections_limit, opts[@"connections"].intValue);
    s.set_int(Settings::download_rate_limit, opts[@"down"].intValue);
    s.set_int(Settings::upload_rate_limit, opts[@"up"].intValue);
    s.set_int(Settings::active_downloads, opts[@"downloads"].intValue);
    s.set_int(Settings::active_seeds, opts[@"seeds"].intValue);
    s.set_int(Settings::active_limit, opts[@"active"].intValue);
    s.set_int(Settings::alert_mask, unsigned(lt::alert_category::error | lt::alert_category::status | lt::alert_category::storage));
    s.set_int(Settings::alert_queue_size, 16384);
    return s;
}

static TPStatus *row(lt::torrent_status const& s, NSString *key) {
    TPStatus *r = [TPStatus new];
    r.identifier = key;
    r.name = text(s.name);
    r.path = text(s.save_path);
    r.problem = s.errc ? text(s.errc.message()) : @"";
    r.size = s.total_wanted;
    // A short transfer can finish before libtorrent updates the cumulative counter.
    r.downloaded = std::max(s.all_time_download, s.total_payload_download);
    r.uploaded = s.all_time_upload;
    r.downRate = s.download_payload_rate;
    r.upRate = s.upload_payload_rate;
    r.added = s.added_time;
    auto last = std::max(s.last_upload, s.last_download);
    r.lastActive = last == lt::time_point{} ? r.added : std::max<int64_t>(r.added,
        std::time(nullptr) - std::chrono::duration_cast<std::chrono::seconds>(lt::clock_type::now() - last).count());
    r.seeds = s.num_seeds;
    r.leeches = std::max(0, s.num_peers - s.num_seeds);
    r.position = int(s.queue_position) + 1;
    r.sequential = bool(s.flags & flags::sequential_download);
    r.metadata = s.has_metadata;
    r.finishedSeconds = s.finished_duration.count();
    r.completed = s.completed_time;
    bool done = s.has_metadata && s.is_finished;
    r.progress = done ? 1.0 : (s.total_wanted > 0 ? double(s.total_wanted_done) / s.total_wanted : 0);
    if (s.errc) r.state = @"error";
    else if (s.flags & flags::paused) {
        if (s.flags & flags::auto_managed) r.state = done ? @"queuedUP" : @"queuedDL";
        else r.state = done ? @"stoppedUP" : @"stoppedDL";
    } else if (s.state == lt::torrent_status::checking_files || s.state == lt::torrent_status::checking_resume_data)
        r.state = @"checkingDL";
    else if (!s.has_metadata) r.state = @"metaDL";
    else if (done) r.state = @"uploading";
    else r.state = r.downRate > 0 ? @"downloading" : @"stalledDL";
    return r;
}

@implementation TPSession {
    std::unique_ptr<lt::session> session;
    std::map<std::string, TransferHandle> handles;
    std::map<TransferHandle, std::string> keys;
    std::set<TransferHandle> pending, dirty;
    std::map<TransferHandle, std::string> moveFailures;
    TransferHandle preview;
    NSURL *folder;
    Options options;
    BOOL localOnly, networkBlocked;
    NSString *networkDevice;
    NSInteger nodeCount;
    NSMutableArray<NSString *> *messages;
    NSMutableDictionary<NSString *,TPStatus *> *updates;
    NSString *writeFailure;
}
- (instancetype)initWithFolder:(NSURL *)url options:(Options)opts localOnly:(BOOL)local
    interface:(NSString *)device blocked:(BOOL)blocked error:(NSError **)error {
    try {
        if ((self = [super init])) {
            folder = url;
            options = [opts copy];
            localOnly = local;
            messages = [NSMutableArray array];
            updates = [NSMutableDictionary dictionary];
            networkDevice = [device copy];
            networkBlocked = blocked;
            lt::session_params params(configuration(opts, local, device, blocked));
            if (blocked) params.flags |= lt::session::paused;
            session = std::make_unique<lt::session>(std::move(params));
        }
        return self;
    } TP_CATCH(nil)
}
- (NSString *)version { return text(lt::version()); }
- (NSInteger)port { return session->listen_port(); }
- (NSInteger)nodes { return nodeCount; }
- (void)apply:(TransferHandle const&)h {
    h.set_max_connections(options[@"perTorrent"].intValue);
    if (localOnly || !options[@"pex"].boolValue) h.set_flags(flags::disable_pex);
    else h.unset_flags(flags::disable_pex);
}
- (BOOL)configure:(Options)opts interface:(NSString *)device blocked:(BOOL)blocked error:(NSError **)error {
    try {
        auto settings = configuration(opts, localOnly, device, blocked);
        bool switching = networkDevice != device && ![networkDevice isEqualToString:device];
        if (switching || blocked != networkBlocked) {
            // Pause the entire session, including previews and forced seeds. Do not alter
            // individual torrent flags. Drain the old listeners before activating a new route.
            session->pause();
            if (switching && !networkBlocked) {
                session->apply_settings(configuration(options, localOnly, networkDevice, true));
                session->get_settings(); // synchronous barrier on libtorrent's network thread
            }
            session->apply_settings(settings);
            session->get_settings();
            if (!blocked) session->resume();
            networkBlocked = blocked;
            networkDevice = [device copy];
            nodeCount = 0;
        } else {
            session->apply_settings(settings);
        }
        options = [opts copy];
        for (auto const& [key, h] : handles) [self apply:h];
        return YES;
    } TP_CATCH(NO)
}
- (void)cancelPreview {
    if (preview.is_valid()) session->remove_torrent(preview);
    preview = {};
}
- (BOOL)beginPreview:(TPSource *)source directory:(NSString *)path error:(NSError **)error {
    try {
        [self cancelPreview];
        auto p = source->params;
        p.save_path = path.fileSystemRepresentation;
        p.flags &= ~(flags::paused | flags::auto_managed);
        p.flags |= flags::duplicate_is_error | flags::upload_mode | flags::default_dont_download;
        if (localOnly || !options[@"pex"].boolValue) p.flags |= flags::disable_pex;
        preview = session->add_torrent(p);
        return YES;
    } TP_CATCH(NO)
}
- (BOOL)readPreview:(TPSource *)source error:(NSError **)error {
    try {
        if (!preview.is_valid()) throw std::runtime_error("Preview cancelled.");
        if (auto info = preview.torrent_file()) {
            source->params.ti = std::make_shared<lt::torrent_info>(*info);
            source->params.info_hashes = info->info_hashes();
        } else if (auto ec = preview.status({}).errc) throw std::runtime_error(ec.message());
        return YES;
    } TP_CATCH(NO)
}
- (NSURL *)file:(NSString *)key {
    return [folder URLByAppendingPathComponent:[key stringByAppendingString:@".fastresume"]];
}
- (void)save:(lt::add_torrent_params const&)p key:(NSString *)key {
    auto bytes = lt::write_resume_data_buf(p);
    NSError *problem = nil;
    auto data = [NSData dataWithBytes:bytes.data() length:bytes.size()];
    auto url = [self file:key];
    if (![data writeToURL:url options:NSDataWritingAtomic error:&problem])
        throw std::runtime_error(problem.localizedDescription.UTF8String);
    // Keep the last completed checkpoint independently readable if the main file is damaged.
    if (![data writeToURL:[url URLByAppendingPathExtension:@"backup"] options:NSDataWritingAtomic error:&problem])
        [messages addObject:problem.localizedDescription];
}
- (void)insert:(lt::add_torrent_params&)p key:(NSString *)key initial:(BOOL)initial {
    std::string id = key.UTF8String;
    if (handles.contains(id)) throw std::runtime_error("This transfer is already in your library.");
    p.flags |= flags::duplicate_is_error | flags::update_subscribe;
    if (localOnly || !options[@"pex"].boolValue) p.flags |= flags::disable_pex;
    auto h = session->add_torrent(p);
    try {
        [self apply:h];
        if (initial) {
            if (options[@"top"].boolValue) h.queue_position_top();
            [self save:p key:key];
        }
        handles.emplace(id, h);
        keys.emplace(h, id);
    } catch (...) {
        session->remove_torrent(h);
        throw;
    }
}
- (BOOL)add:(TPSource *)source directory:(NSString *)path skipped:(NSIndexSet *)skipped
    stopped:(BOOL)stopped sequential:(BOOL)sequential error:(NSError **)error {
    try {
        auto p = source->params;
        p.save_path = path.fileSystemRepresentation;
        if (stopped) {
            p.flags |= flags::paused;
            p.flags &= ~flags::auto_managed;
        } else {
            p.flags &= ~flags::paused;
            p.flags |= flags::auto_managed;
        }
        if (sequential) p.flags |= flags::sequential_download;
        if (options[@"preallocate"].boolValue) p.storage_mode = lt::storage_mode_allocate;
        if (p.ti && skipped.count) {
            auto const& layout = p.ti->layout();
            p.file_priorities.assign(layout.num_files(), lt::default_priority);
            NSUInteger visible = 0;
            for (auto i : layout.file_range()) {
                if (layout.pad_file_at(i) || [skipped containsIndex:visible++])
                    p.file_priorities[size_t(int(i))] = lt::dont_download;
            }
        }
        [self insert:p key:source.identifier initial:YES];
        return YES;
    } TP_CATCH(NO)
}
- (NSNumber *)restore:(NSString *)key data:(NSData *)bytes directory:(NSString *)path
    paused:(BOOL)paused repair:(BOOL)repair error:(NSError **)error {
    try {
        auto p = lt::read_resume_data({static_cast<char const*>(bytes.bytes), ptrdiff_t(bytes.length)});
        auto hashes = p.ti ? p.ti->info_hashes() : p.info_hashes;
        std::ostringstream v1, v2;
        if (hashes.has_v1()) v1 << hashes.v1;
        if (hashes.has_v2()) v2 << hashes.v2;
        if (key.UTF8String != v1.str() && key.UTF8String != v2.str())
            throw std::runtime_error("The resume file belongs to another torrent.");
        bool running = !(p.flags & flags::paused) || bool(p.flags & flags::auto_managed);
        if (paused || repair) {
            p.flags |= flags::paused;
            p.flags &= ~flags::auto_managed;
        }
        if (repair) p.save_path = path.fileSystemRepresentation;
        [self insert:p key:key initial:repair];
        return @(running);
    } TP_CATCH(nil)
}
- (BOOL)remove:(NSString *)key deleteFiles:(BOOL)files error:(NSError **)error {
    try {
        auto h = handles.at(key.UTF8String);
        session->remove_torrent(h, files ? lt::session::delete_files : lt::remove_flags_t{});
        pending.erase(h);
        dirty.erase(h);
        moveFailures.erase(h);
        handles.erase(key.UTF8String);
        keys.erase(h);
        [updates removeObjectForKey:key];
        auto url = [self file:key];
        [[NSFileManager defaultManager] removeItemAtURL:url error:nullptr];
        [[NSFileManager defaultManager] removeItemAtURL:[url URLByAppendingPathExtension:@"backup"] error:nullptr];
        return YES;
    } TP_CATCH(NO)
}

- (BOOL)perform:(TPAction)action key:(NSString *)key value:(NSString *)value index:(int)index error:(NSError **)error {
    try {
        auto h = handles.at(key.UTF8String);
        switch (action) {
            case TPActionStart:
            case TPActionUnforce:
                h.clear_error();
                h.set_flags(flags::auto_managed);
                h.resume();
                break;
            case TPActionStop:
                h.unset_flags(flags::auto_managed);
                h.pause();
                break;
            case TPActionForce:
                h.clear_error();
                h.unset_flags(flags::auto_managed);
                h.resume();
                break;
            case TPActionTop: h.queue_position_top(); break;
            case TPActionUp: h.queue_position_up(); break;
            case TPActionDown: h.queue_position_down(); break;
            case TPActionBottom: h.queue_position_bottom(); break;
            case TPActionCheck: h.force_recheck(); break;
            case TPActionAnnounce: h.force_reannounce(); break;
            case TPActionSequential:
                if (h.flags() & flags::sequential_download) h.unset_flags(flags::sequential_download);
                else h.set_flags(flags::sequential_download);
                break;
            case TPActionFirstLast: {
                auto info = h.torrent_file();
                if (!info) throw std::runtime_error("Wait for the file list before prioritizing pieces.");
                auto const& layout = info->layout();
                auto priorities = h.get_file_priorities();
                for (auto i : layout.file_range()) {
                    if (layout.pad_file_at(i) || !layout.file_size(i)) continue;
                    auto priority = priorities.at(int(i));
                    if (priority == lt::dont_download) continue;
                    if (index) priority = lt::top_priority;
                    h.piece_priority(layout.map_file(i, 0, 1).piece, priority);
                    h.piece_priority(layout.map_file(i, layout.file_size(i) - 1, 1).piece, priority);
                }
                break;
            }
            case TPActionMove:
                moveFailures.erase(h);
                h.move_storage(value.fileSystemRepresentation, lt::move_flags_t::fail_if_exist);
                break;
            case TPActionTracker:
                h.add_tracker(lt::announce_entry(value.UTF8String));
                h.force_reannounce();
                break;
            case TPActionPeer: {
                auto point = [value rangeOfString:@":" options:NSBackwardsSearch];
                if (point.location == NSNotFound) throw std::runtime_error("Enter an IP address and port.");
                auto host = [[value substringToIndex:point.location] stringByTrimmingCharactersInSet:
                    [NSCharacterSet characterSetWithCharactersInString:@"[]"]];
                auto ip = lt::make_address(host.UTF8String);
                int port = [value substringFromIndex:point.location + 1].intValue;
                if (port < 1 || port > 65535 || (localOnly && !ip.is_loopback()))
                    throw std::runtime_error("Invalid peer address or port.");
                h.connect_peer({ip, static_cast<unsigned short>(port)});
                break;
            }
            case TPActionPriority: {
                auto info = h.torrent_file();
                int priority = value.intValue;
                if (!info || index < 0 || index >= info->num_files() || priority < 0 || priority > 7)
                    throw std::runtime_error("Invalid file priority.");
                h.file_priority(lt::file_index_t(index), lt::download_priority_t(std::uint8_t(priority == 1 ? 4 : priority)));
                break;
            }
        }
        dirty.insert(h);
        return YES;
    } TP_CATCH(NO)
}

- (void)put:(lt::torrent_status const&)status {
    auto entry = keys.find(status.handle);
    if (entry == keys.end()) return; // Metadata previews aren't library entries.
    auto key = text(entry->second);
    if (status.need_save_resume_data) dirty.insert(status.handle);
    auto current = row(status, key);
    auto failed = moveFailures.find(status.handle);
    if (failed != moveFailures.end()) {
        current.problem = text(failed->second);
        current.state = @"error";
    }
    updates[key] = current;
}

// Keep a single alert consumer so checkpoints cannot discard status deltas.
- (BOOL)drain {
    std::vector<lt::alert *> alerts;
    session->pop_alerts(&alerts);
    BOOL received = NO;
    for (auto *alert : alerts) {
        if (auto *state = lt::alert_cast<lt::state_update_alert>(alert)) {
            for (auto const& s : state->status) [self put:s];
            received = YES;
        } else if (auto *saved = lt::alert_cast<lt::save_resume_data_alert>(alert)) {
            if (!pending.erase(saved->handle)) continue;
            try {
                [self save:saved->params key:text(keys.at(saved->handle))];
            } catch (std::exception const& e) { writeFailure = text(e.what()); }
        } else if (auto *failed = lt::alert_cast<lt::save_resume_data_failed_alert>(alert)) {
            if (pending.erase(failed->handle)) writeFailure = text(failed->message());
        } else if (auto *dht = lt::alert_cast<lt::dht_stats_alert>(alert)) {
            nodeCount = 0;
            for (auto const& bucket : dht->routing_table) nodeCount += bucket.num_nodes;
        } else if (auto *moved = lt::alert_cast<lt::storage_moved_alert>(alert)) {
            if (!keys.contains(moved->handle)) continue;
            dirty.insert(moved->handle);
            [self put:moved->handle.status(TransferHandle::query_name | TransferHandle::query_save_path)];
        } else if (auto *failed = lt::alert_cast<lt::storage_moved_failed_alert>(alert)) {
            if (!keys.contains(failed->handle)) continue;
            moveFailures[failed->handle] = "Couldn’t move files. " + failed->error.message();
            [messages addObject:text(failed->message())];
            [self put:failed->handle.status(TransferHandle::query_name | TransferHandle::query_save_path)];
        } else if (lt::alert_cast<lt::torrent_error_alert>(alert)
                || lt::alert_cast<lt::torrent_delete_failed_alert>(alert)
                || lt::alert_cast<lt::listen_failed_alert>(alert)
                || lt::alert_cast<lt::file_error_alert>(alert)) {
            [messages addObject:text(alert->message())];
        }
    }
    return received;
}
- (NSArray<TPStatus *> *)changes:(BOOL)full error:(NSError **)error {
    try {
        [self drain];
        auto query = TransferHandle::query_name | TransferHandle::query_save_path;
        if (!localOnly && !networkBlocked && options[@"dht"].boolValue) session->post_dht_stats();
        if (full) {
            for (auto const& s : session->get_torrent_status([](auto const&) { return true; }, query))
                [self put:s];
        } else if (!handles.empty()) {
            session->post_torrent_updates(query);
            auto until = std::chrono::steady_clock::now() + 100ms;
            do {
                session->wait_for_alert(20ms);
                if ([self drain]) break;
            } while (std::chrono::steady_clock::now() < until);
        }
        auto result = updates.allValues;
        [updates removeAllObjects];
        return result;
    } TP_CATCH(nil)
}
- (NSArray<NSString *> *)takeMessages {
    NSArray *result = [messages copy];
    [messages removeAllObjects];
    return result;
}
- (BOOL)checkpoint:(BOOL)flush error:(NSError **)error {
    try {
        auto deadline = std::chrono::steady_clock::now() + 10s;
        auto wait = [&] {
            while (!pending.empty()) {
                if (std::chrono::steady_clock::now() >= deadline)
                    throw std::runtime_error("Timed out saving resume data.");
                session->wait_for_alert(100ms);
                [self drain];
            }
        };
        [self drain];
        if (flush) wait();
        auto mode = TransferHandle::save_info_dict;
        if (flush) mode |= TransferHandle::flush_disk_cache;
        // Changed statuses and explicit commands mark handles dirty. Avoid a
        // synchronous trip to the network thread for every idle transfer.
        if (flush) for (auto const& [key, h] : handles) dirty.insert(h);
        for (auto it = dirty.begin(); it != dirty.end();) {
            if (pending.contains(*it)) { ++it; continue; }
            it->save_resume_data(mode);
            pending.insert(*it);
            it = dirty.erase(it);
        }
        if (flush) wait();
        if (writeFailure) {
            report(error, writeFailure);
            writeFailure = nil;
            return NO;
        }
        return YES;
    } TP_CATCH(NO)
}
- (NSArray<TPFile *> *)files:(NSString *)key error:(NSError **)error {
    try {
        auto h = handles.at(key.UTF8String);
        auto info = h.torrent_file();
        return info ? list(*info, &h) : @[];
    } TP_CATCH(nil)
}
- (NSArray *)trackers:(NSString *)key error:(NSError **)error {
    try {
        NSMutableArray *result = [NSMutableArray array];
        for (auto const& t : handles.at(key.UTF8String).trackers()) {
            int peers = 0, seeds = 0, status = t.verified ? 2 : 1;
            NSString *message = @"";
            for (auto const& endpoint : t.endpoints) {
                for (auto const& info : endpoint.info_hashes) {
                    peers = std::max(peers, info.scrape_incomplete);
                    seeds = std::max(seeds, info.scrape_complete);
                    if (info.updating) status = 3;
                    else if (info.last_error && !t.verified) {
                        status = 4;
                        message = text(info.last_error.message());
                    }
                }
            }
            [result addObject:@{@"url":text(t.url), @"msg":message, @"status":@(status),
                @"numPeers":@(peers), @"numSeeds":@(seeds)}];
        }
        return result;
    } TP_CATCH(nil)
}
- (NSArray *)peers:(NSString *)key error:(NSError **)error {
    try {
        std::vector<lt::peer_info> peers;
        handles.at(key.UTF8String).get_peer_info(peers);
        NSMutableArray *result = [NSMutableArray array];
        for (auto const& p : peers) {
            if (p.flags & lt::peer_info::i2p_socket) continue;
            auto ip = p.remote_endpoint().address().to_string() + ":" + std::to_string(p.remote_endpoint().port());
            [result addObject:@{@"address":text(ip), @"client":text(p.client), @"progress":@(p.progress),
                @"dlSpeed":@(p.down_speed), @"upSpeed":@(p.up_speed)}];
        }
        return result;
    } TP_CATCH(nil)
}
- (NSArray *)pieces:(NSString *)key error:(NSError **)error {
    try {
        auto h = handles.at(key.UTF8String);
        auto s = h.status(TransferHandle::query_pieces);
        std::vector<int> available;
        h.piece_availability(available);
        NSMutableArray *pieces = [NSMutableArray array], *counts = [NSMutableArray array];
        for (auto have : s.pieces) [pieces addObject:have ? @2 : @0];
        for (auto count : available) [counts addObject:@(count)];
        return @[pieces, counts];
    } TP_CATCH(nil)
}
@end
