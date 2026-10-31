"""Authenticated image upload; references are durably recorded in Supabase."""
import os

import requests
from flask import abort, request
from PIL import Image, UnidentifiedImageError
from werkzeug.utils import secure_filename


def upload(file=None):
    from login import get_current_identity
    from db import get_supabase_admin
    identity=get_current_identity()
    if not identity.get('is_authenticated'):
        abort(401)
    image=file or request.files.get('image')
    if not image or not image.filename:
        abort(400,description='Choose an image.')
    raw=image.stream.read(10*1024*1024+1)
    if len(raw)>10*1024*1024:
        abort(413)
    from io import BytesIO
    try:
        with Image.open(BytesIO(raw)) as opened:
            if opened.format not in {'JPEG','PNG','WEBP'} or opened.width*opened.height>40000000:
                raise ValueError
            opened.verify()
    except (UnidentifiedImageError,ValueError,OSError):
        abort(400,description='Upload a valid JPEG, PNG, or WebP image.')
    account=os.environ.get('CF_ACCOUNT_ID')
    token=os.environ.get('CF_IMAGES_TOKEN')
    delivery_hash=os.environ.get('CF_IMAGES_HASH')
    if not all((account,token,delivery_hash)):
        abort(503,description='Configure CF_ACCOUNT_ID, CF_IMAGES_TOKEN and CF_IMAGES_HASH for image uploads.')
    try:
        response=requests.post(f'https://api.cloudflare.com/client/v4/accounts/{account}/images/v1',
            headers={'Authorization':'Bearer '+token},
            files={'file':(secure_filename(image.filename),raw,image.mimetype)},timeout=(5,40))
        response.raise_for_status()
        payload=response.json()
        if not payload.get('success'):
            raise ValueError
        image_id=payload['result']['id']
    except (requests.RequestException,KeyError,ValueError):
        abort(502,description='Image upload provider is temporarily unavailable.')
    url=f'https://imagedelivery.net/{delivery_hash}/{image_id}/public'
    get_supabase_admin().table('uploaded_images').insert({'actor_id':identity['user_id'],
        'provider':'cloudflare_images','provider_id':image_id,'url':url}).execute()
    return dict(ok=True,success=True,image_url=url,image_id=image_id,variant='public')
