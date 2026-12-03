@echo off
rem Generates a test CA and a broker certificate for CN=localhost (SAN: localhost, 127.0.0.1).
rem Run from the folder where the certs\ directory should be created. Requires OpenSSL.
set PATH=%PATH%;C:\Program Files\OpenSSL-Win64\bin
mkdir certs 2>nul
cd certs
openssl genrsa -out ca.key 2048
openssl req -x509 -new -nodes -key ca.key -sha256 -days 365 -out ca.crt -subj "/CN=MyTestCA"
openssl genrsa -out server.key 2048
openssl req -new -key server.key -out server.csr -subj "/CN=localhost"
echo subjectAltName=DNS:localhost,IP:127.0.0.1> server.ext
openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out server.crt -days 365 -sha256 -extfile server.ext
openssl x509 -in server.crt -noout -subject -issuer -dates -ext subjectAltName
