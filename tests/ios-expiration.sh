#!/bin/bash
# Exercise the production expiration callback with stand-ins for iOS scheduler objects.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
{
cat <<'SWIFT'
final class Grant { var expirationHandler:(()->Void)? }
struct DispatchQueue {
    static let main=DispatchQueue()
    func async(_ block:()->Void){block()}
}
final class Transfers {
    var continuing=[Int:Grant]()
    var saves=0, pauses=0, expirations=0
    func markExpiration(_ id:Int){expirations+=1}
    func finishTime(_ id:Int,_ success:Bool){
        precondition(!success)
        continuing[id]=nil
    }
    func enterBackgroundIfNeeded(){saves+=1}
    func pause(_ id:Int){pauses+=1}
    func attach(_ id:Int,_ active:Grant){
        continuing[id]=active
SWIFT
sed -n '/^                active.expirationHandler=/,/^                }$/p' ios/Transfers.swift
cat <<'SWIFT'
    }
}
let transfers=Transfers(), old=Grant(), current=Grant()
transfers.attach(1,old)
transfers.attach(1,current)
old.expirationHandler!()
precondition(transfers.continuing[1] === current && transfers.saves==0)
current.expirationHandler!()
current.expirationHandler!()
precondition(transfers.continuing.isEmpty && transfers.saves==1 && transfers.pauses==0 && transfers.expirations==1)
print("IOS_EXPIRATION_WITHOUT_PAUSE_OK")
SWIFT
} > "$tmp/main.swift"
xcrun swift -module-cache-path "build/expiration-cache" "$tmp/main.swift"
