<?php
// Photo storage: S3 when S3_BUCKET is set, local disk (/var/www/uploads) otherwise.
function s3_enabled(): bool { return (string)getenv('S3_BUCKET') !== ''; }

function s3_client(bool $forPresign = false): Aws\S3\S3Client {
    require_once '/var/www/vendor/autoload.php';
    $cfg = ['version' => 'latest', 'region' => getenv('AWS_REGION') ?: 'us-east-1'];
    $ep = ($forPresign ? getenv('S3_PUBLIC_ENDPOINT') : '') ?: getenv('S3_ENDPOINT');
    if ($ep) { $cfg['endpoint'] = $ep; $cfg['use_path_style_endpoint'] = true; }
    // No credentials set here: the SDK uses the EC2 instance role (or AWS_* env vars in dev).
    return new Aws\S3\S3Client($cfg);
}

function store_photo(string $tmp, string $name, string $mime): void {
    if (s3_enabled()) {
        s3_client()->putObject([
            'Bucket' => getenv('S3_BUCKET'), 'Key' => "reports/$name",
            'SourceFile' => $tmp, 'ContentType' => $mime, 'ServerSideEncryption' => 'AES256',
        ]);
    } elseif (!move_uploaded_file($tmp, "/var/www/uploads/$name")) {
        throw new RuntimeException('Could not store photo');
    }
}

// Short-lived pre-signed URL (S3) or null when stored locally.
function photo_presigned_url(string $name): ?string {
    if (!s3_enabled()) return null;
    $c = s3_client(true);
    $cmd = $c->getCommand('GetObject', ['Bucket' => getenv('S3_BUCKET'), 'Key' => "reports/$name"]);
    return (string)$c->createPresignedRequest($cmd, '+5 minutes')->getUri();
}
