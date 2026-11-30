#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
export LAB_MONGO_SOURCE=$(openssl rand -hex 24)
export LAB_MONGO_RESTORE=$(openssl rand -hex 24)
project="mongo-restore-$(date +%s)-$$"
archive=$(mktemp)
chmod 600 "$archive"
d(){ docker compose --project-name "$project" "$@"; }
trap 'd down -v >/dev/null 2>&1 || true; rm -f "$archive"; unset LAB_MONGO_SOURCE LAB_MONGO_RESTORE' EXIT
d up -d
mongo(){ local service=$1 password=$2; shift 2; d exec -T "$service" mongosh --quiet --username lab-admin --password "$password" --authenticationDatabase admin "$@"; }
wait_ready(){ for _ in $(seq 1 90); do if mongo "$1" "$2" --eval 'if(db.adminCommand({ping:1}).ok!==1)quit(1)' >/dev/null 2>&1; then return; fi; sleep 1; done; return 1; }
wait_ready source "$LAB_MONGO_SOURCE"
wait_ready restore "$LAB_MONGO_RESTORE"
mongo source "$LAB_MONGO_SOURCE" --eval 'const c=db.getSiblingDB("checkout");c.createCollection("orders",{validator:{$jsonSchema:{bsonType:"object",required:["orderId","amount"],properties:{orderId:{bsonType:"string"},amount:{bsonType:"int",minimum:1}}}}});c.orders.createIndex({orderId:1},{unique:true});c.orders.insertMany([{orderId:"demo-001",amount:Int32(125)},{orderId:"demo-002",amount:Int32(250)}]);' >/dev/null
content='const c=db.getSiblingDB("checkout");print(JSON.stringify(c.orders.find({}, {_id:0}).sort({orderId:1}).toArray()));'
original=$(mongo source "$LAB_MONGO_SOURCE" --eval "$content")
d exec -T source mongodump --username lab-admin --password "$LAB_MONGO_SOURCE" --authenticationDatabase admin --db checkout --archive --gzip > "$archive"
test -s "$archive"
checksum=$(shasum -a 256 "$archive" | cut -d' ' -f1)
d exec -T restore mongorestore --username lab-admin --password "$LAB_MONGO_RESTORE" --authenticationDatabase admin --archive --gzip < "$archive"
test "$(shasum -a 256 "$archive" | cut -d' ' -f1)" = "$checksum"
test "$(mongo restore "$LAB_MONGO_RESTORE" --eval "$content")" = "$original"
mongo restore "$LAB_MONGO_RESTORE" --eval 'const c=db.getSiblingDB("checkout"); if(c.orders.countDocuments({})!==2)quit(1); if(!c.orders.getIndexes().some(i=>i.unique&&i.key.orderId===1))quit(1);if(!c.getCollectionInfos({name:"orders"})[0].options.validator)quit(1);try{c.orders.insertOne({orderId:"demo-003",amount:Int32(-1)});quit(1)}catch(e){if(e.code!==121)quit(1)}' >/dev/null
echo "PASS: MongoDB archive restored two synthetic documents, unique index and validation; SHA-256=$checksum"
